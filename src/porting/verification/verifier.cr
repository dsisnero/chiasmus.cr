module Porting::Verification
  # Verification is an explicitly invoked service over a project reader.
  # Ledger readers and ordinary project updates never invoke a runner.
  class Verifier
    def initialize(project : Project, runner : Runner, receipts : ReceiptStore, *, work_directory : String)
      initialize(-> { project.read }, runner, receipts, work_directory: work_directory)
    end

    def initialize(@read : Proc(Channel(Outcome(ProjectSnapshot))), @runner : Runner, @receipts : ReceiptStore,
                   *, @work_directory : String)
      Validation.absolute(@work_directory, "verification work directory")
    end

    def verify(id : String, profile : Profile, *, expected_revision : Revision, check_ids : Enumerable(String),
               cancellation : Cancellation = Cancellation.new) : Channel(Outcome(Receipt))
      ids = check_ids.to_a.dup
      run(Receipt) do
        verify_selected(id, profile, expected_revision, ids, cancellation)
      end
    end

    # Read-only comparison against the authoritative stored receipt. No runner
    # commands are invoked while checking freshness.
    def freshness(sha256 : String, profile : Profile) : Channel(Outcome(Freshness))
      run(Freshness) do
        if receipt = fetch_receipt(sha256)
          observed = compare_snapshot(receipt, profile, read)
          if observed.fresh? && read.revision != receipt.revision
            Freshness.new(FreshnessReason::LedgerChanged)
          else
            observed
          end
        else
          Freshness.new(FreshnessReason::MissingReceipt)
        end
      end
    end

    # Load immutable evidence through the configured store and check its content address.
    def stored_receipt(sha256 : String) : Channel(Outcome(Receipt?))
      run(Receipt?) { fetch_receipt(sha256) }
    end

    # Compare against a supplied transaction snapshot without opening another
    # project reader. Current files and tools are captured afresh.
    def freshness_against(receipt : Receipt, profile : Profile, snapshot : ProjectSnapshot) : Channel(Outcome(Freshness))
      run(Freshness) { compare_snapshot(receipt, profile, snapshot) }
    end

    # The external portion of freshness. Completion may use this only after
    # validating an authoritative adoption of the exact pre/post ledger images.
    def external_freshness(receipt : Receipt, profile : Profile, snapshot : ProjectSnapshot) : Channel(Outcome(Freshness))
      run(Freshness) { compare_receipt_inputs(receipt, profile, snapshot) }
    end

    private def fetch_receipt(sha256 : String) : Receipt?
      unless sha256.matches?(/\A[0-9a-f]{64}\z/)
        Validation.invalid("Expected a lowercase SHA-256 verification receipt key")
      end
      if receipt = @receipts.fetch(sha256).receive.value!
        unless receipt.sha256 == sha256 && receipt.consistent?
          ProjectError.raise_for(FailureCode::InvalidStore, "Stored verification evidence is inconsistent with its key")
        end
        receipt
      end
    end

    private def compare_snapshot(receipt : Receipt, profile : Profile, snapshot : ProjectSnapshot) : Freshness
      return receipt.stability unless receipt.stability.fresh?
      unless ledger_matches?(snapshot, receipt.revision, receipt.inputs)
        return Freshness.new(FreshnessReason::LedgerChanged)
      end

      compare_receipt_inputs(receipt, profile, snapshot)
    end

    private def compare_receipt_inputs(receipt : Receipt, profile : Profile, snapshot : ProjectSnapshot) : Freshness
      return receipt.stability unless receipt.stability.fresh?

      compare_external(snapshot, receipt.inputs, profile) { profile.select(receipt.checks.map(&.invocation.check_id)) }
    end

    private def verify_selected(id : String, profile : Profile, expected_revision : Revision, check_ids : Array(String),
                                cancellation : Cancellation) : Receipt
      if id.blank? || !id.valid_encoding? || id.includes?('\0')
        ProjectError.raise_for(FailureCode::InvalidID, "Expected an exact nonblank UTF-8 inventory ID")
      end
      snapshot = read
      unless snapshot.revision == expected_revision
        ProjectError.raise_for(FailureCode::RevisionConflict, "Expected revision does not match the project revision", snapshot.revision)
      end
      unless snapshot.inventory.row?(id)
        ProjectError.raise_for(FailureCode::MissingID, "Unknown exact inventory ID #{id.inspect}", snapshot.revision)
      end
      checks = profile.select(check_ids)
      with_staging do |staging|
        inputs = CapturedInputs.new(profile, snapshot, checks, @runner.fingerprint, staging)
        unless inputs.staged_files_match?
          ProjectError.raise_for(FailureCode::VerificationInputFailed, "Staged verification inputs differ from their captured fingerprints")
        end
        invocations = checks.map { |check| inputs.invocation(check) }
        results = [] of CheckResult
        intact = true
        invocations.each do |invocation|
          result = @runner.run(invocation, cancellation).receive
          results << CheckResult.new(invocation, result)
          intact = inputs.staged_files_match?
          break unless intact
        end
        stability = if intact
                      compare_live(snapshot.revision, inputs.fingerprints, profile) { checks }
                    else
                      Freshness.new(FreshnessReason::InputsChanged, "Staged verification inputs changed during execution")
                    end
        @receipts.append(Receipt.new(id, snapshot.revision, inputs.fingerprints, results, stability, Time.utc)).receive.value!
      end
    end

    private def compare_live(revision : Revision, expected : Fingerprints, profile : Profile, & : -> Array(Check)) : Freshness
      snapshot = read
      return Freshness.new(FreshnessReason::LedgerChanged) unless ledger_matches?(snapshot, revision, expected)

      observed = compare_external(snapshot, expected, profile) { yield }
      if observed.fresh? && read.revision != revision
        Freshness.new(FreshnessReason::LedgerChanged)
      else
        observed
      end
    end

    private def ledger_matches?(snapshot : ProjectSnapshot, revision : Revision, expected : Fingerprints) : Bool
      snapshot.revision == revision && snapshot.inventory.provenance.sha256 == expected.ledger_sha256
    end

    private def compare_external(snapshot : ProjectSnapshot, expected : Fingerprints, profile : Profile, & : -> Array(Check)) : Freshness
      return Freshness.new(FreshnessReason::ProfileChanged) unless expected.profile_sha256 == profile.sha256
      runner_sha256 = @runner.fingerprint
      return Freshness.new(FreshnessReason::ToolChanged) unless expected.runner_sha256 == runner_sha256

      current = CapturedInputs.new(profile, snapshot, yield, runner_sha256).fingerprints
      if current.baseline_sha256 != expected.baseline_sha256
        Freshness.new(FreshnessReason::LedgerChanged)
      elsif current.tools != expected.tools || @runner.fingerprint != runner_sha256
        Freshness.new(FreshnessReason::ToolChanged)
      elsif current.files != expected.files
        Freshness.new(FreshnessReason::InputsChanged)
      else
        Freshness.new(FreshnessReason::Fresh)
      end
    rescue error : ProjectError
      raise error unless error.failure.code.in?(FailureCode::MissingVerificationInput, FailureCode::VerificationInputFailed)

      Freshness.new(FreshnessReason::InputsUnavailable, error.message)
    end

    private def read : ProjectSnapshot
      @read.call.receive.value!
    end

    private def with_staging(&)
      path = File.join(@work_directory, "porting-verification-#{Random::Secure.hex(16)}")
      Dir.mkdir(path, 0o700)
      begin
        yield path
      ensure
        remove_staging(path)
      end
    end

    private def remove_staging(path : String) : Nil
      if File.info?(path, follow_symlinks: false).try(&.directory?)
        Dir.each_child(path) { |child| remove_staging(File.join(path, child)) }
        Dir.delete(path)
      else
        File.delete?(path)
      end
    end

    private def run(type : T.class, &work : -> T) : Channel(Outcome(T)) forall T
      response = Channel(Outcome(T)).new(1)
      spawn deliver(response, work)
      response
    end

    private def deliver(response : Channel(Outcome(T)), work : Proc(T)) : Nil forall T
      response.send(Outcome(T).new(work.call))
    rescue error : ProjectError
      response.send(Outcome(T).new(error.failure))
    rescue error : IO::Error | JSON::ParseException
      response.send(Outcome(T).new(Failure.new(FailureCode::VerificationInputFailed, error.message || "Verification failed")))
    ensure
      response.close
    end
  end
end
