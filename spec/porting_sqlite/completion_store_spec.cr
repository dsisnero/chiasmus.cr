require "spec"
require "../testdata/porting/completion_fixture"

private alias Finish = Porting::Completion
private alias Verify = Porting::Verification

private def completion_fixture(*, enabled : Bool = true, &)
  pending! "Unix process groups are unsupported on this platform" unless Verify::ProcessRunner.supported?
  parent = File.join(ENV["PORTING_SQLITE_TEST_TMPDIR"]? || Dir.tempdir, "porting completion % + #{Random::Secure.hex(8)}")
  Dir.mkdir(parent, 0o700)
  CompletionFixture.write_workspace(parent)
  directory = File.join(parent, "ledger")
  store = Porting::SQLiteStore.seed(directory, CompletionFixture::SEED, completion: enabled).receive.value!
  yield parent, directory, store, store.read.receive.value!.revision
ensure
  CompletionFixture.remove(parent) if parent
end

private def finish_op(name : String) : Porting::OperationID
  Porting::OperationID.new(name)
end

private def findings(report : Finish::Assessment, criterion : Finish::Criterion) : Array(Finish::Finding)
  report.findings.select { |finding| finding.criterion == criterion }
end

private class ReadOnlyFixtureRunner < Verify::Runner
  def initialize(@fingerprint : String)
  end

  getter fingerprint : String

  def run(invocation : Verify::Invocation, cancellation : Verify::Cancellation) : Channel(Verify::Execution)
    raise "Assessment and completion cannot execute verification commands"
  end
end

describe Porting::Completion::Service do
  it "commits reviewed exact coverage and exposes the certificate for its exact post-image" do
    completion_fixture do |parent, directory, store, revision|
      sidecar = Verify::SQLiteReceiptStore.seed(File.join(parent, "receipt-store"), revision.project_id).receive.value!
      runner = Verify::ProcessRunner.new
      verifier = CompletionFixture.verifier(store, parent, runner: runner, store: sidecar)
      profile = CompletionFixture.profile(parent)
      policy = CompletionFixture.policy(all_checks: true)
      evidence = verifier.verify("exact", profile, expected_revision: revision, check_ids: %w[mapping tests surface oracle review]).receive.value!
      evaluator = CompletionFixture.verifier(store, parent, runner: ReadOnlyFixtureRunner.new(runner.fingerprint), store: sidecar)
      service = Finish::Service.new(store, evaluator, policy, profile)
      token = finish_op("complete")
      report = service.check("exact", evidence: evidence.sha256).receive.value!
      report.ready?.should be_true
      report.findings.all?(&.status.satisfied?).should be_true
      preview = service.dry_run_complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.value!
      preview.after_json.should contain(%("recorded_status":"ported"))
      preview.after_json.should contain("2.3000000000000000000007")
      preview.after_json.should contain(%("notes":"preserve this"))
      store.read.receive.value!.revision.should eq(revision)
      store.history(token).receive.value!.should be_nil
      service.receipt(token).receive.value!.should be_nil

      receipt = service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.value!
      receipt.evidence_sha256.should eq(evidence.sha256)
      receipt.policy_sha256.should eq(policy.sha256)
      receipt.before_ledger_sha256.should eq(evidence.inputs.ledger_sha256)
      receipt.result_sha256.should eq(Digest::SHA256.hexdigest(preview.after_json))
      reopened = Porting::SQLiteStore.open(directory).receive.value!
      reopened.history(token).receive.value!.should eq(preview)
      after = reopened.read.receive.value!
      after.revision.should eq(preview.after_revision)
      after.inventory.provenance.sha256.should eq(receipt.after_ledger_sha256)
      after.inventory.row?("exact").try(&.decision.recorded_status).should eq("ported")
      reopened_service = Finish::Service.new(reopened, evaluator, policy, profile)
      reopened_service.receipt(token).receive.value!.should eq(receipt)
      reopened_service.check("exact").receive.value!.ready?.should be_true
      reopened_service.check("exact", evidence: evidence.sha256).receive.value!.ready?.should be_true
      verifier.freshness(evidence.sha256, profile).receive.value!.reason.should eq(Verify::FreshnessReason::LedgerChanged)
      changed_policy = Finish::Service.new(reopened, evaluator, CompletionFixture.policy(version: "2", all_checks: true), profile)
      changed_policy_finding = findings(changed_policy.check("exact").receive.value!, Finish::Criterion::Verification).first
      changed_policy_finding.status.should eq(Finish::Status::Stale)
      changed_policy_finding.message.should contain("policy changed")
      changed_profile = Finish::Service.new(reopened, evaluator, policy, CompletionFixture.profile(parent, version: "2"))
      findings(changed_profile.check("exact").receive.value!, Finish::Criterion::Verification).first.freshness.try(&.reason).should eq(Verify::FreshnessReason::ProfileChanged)

      File.write(File.join(parent, "target", "configuration"), "modified externally")
      stale = reopened_service.check("exact").receive.value!
      findings(stale, Finish::Criterion::Verification).first.status.should eq(Finish::Status::Stale)
      findings(stale, Finish::Criterion::Verification).first.freshness.try(&.reason).should eq(Verify::FreshnessReason::InputsChanged)
      retry_receipt = reopened_service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.value!
      retry_receipt.should eq(receipt)
      changed_policy.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      other = reopened.update_id("other", Porting::UpdatePatch.new(notes: "later"), expected_revision: after.revision, operation_id: finish_op("other")).receive.value!
      findings(reopened_service.check("exact").receive.value!, Finish::Criterion::Verification).first.freshness.try(&.reason).should eq(Verify::FreshnessReason::LedgerChanged)
      reopened_service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.value!.should eq(receipt)
      reopened.read.receive.value!.revision.should eq(other.after_revision)
    end
  end

  it "characterizes exact IDs, absent, insufficient, unsupported, stale and zero execution evidence" do
    completion_fixture do |parent, _, store, revision|
      profile = CompletionFixture.profile(parent)
      verifier = CompletionFixture.verifier(store, parent)
      policy = CompletionFixture.policy
      service = Finish::Service.new(store, verifier, policy, profile)
      %w[alias Exact absent].each do |id|
        report = service.check(id).receive.value!
        report.ready?.should be_false
        findings(report, Finish::Criterion::Identity).first.status.should eq(Finish::Status::Missing)
        service.complete(id, evidence: "0" * 64, expected_revision: revision, operation_id: finish_op("absent")).receive.failure?.try(&.code).should eq(Porting::FailureCode::MissingID)
      end
      imported = Finish::Service.new(store, verifier, CompletionFixture.policy(id: "other"), profile).check("other").receive.value!
      imported.ready?.should be_false
      findings(imported, Finish::Criterion::Verification).first.status.should eq(Finish::Status::Missing)
      excluded = service.check("other").receive.value!
      findings(excluded, Finish::Criterion::Identity).first.status.should eq(Finish::Status::Unmet)
      skipped = Finish::Service.new(store, verifier, CompletionFixture.policy(id: "skip"), profile).check("skip").receive.value!
      findings(skipped, Finish::Criterion::Transition).first.status.should eq(Finish::Status::Unmet)
      missing = service.check("exact", evidence: "0" * 64).receive.value!
      findings(missing, Finish::Criterion::Verification).first.status.should eq(Finish::Status::Missing)
      malformed = service.check("exact", evidence: "not-a-sha").receive
      malformed.failure?.try(&.code).should eq(Porting::FailureCode::InvalidCompletion)

      partial = verifier.verify("exact", profile, expected_revision: revision, check_ids: ["mapping"]).receive.value!
      partial.evidence?.should be_true
      results = service.check("exact", evidence: partial.sha256).receive.value!
      findings(results, Finish::Criterion::ReviewedMapping).first.status.should eq(Finish::Status::Satisfied)
      findings(results, Finish::Criterion::ExecutedTest).first.status.should eq(Finish::Status::Missing)
      service.dry_run_complete("exact", evidence: partial.sha256, expected_revision: revision,
        operation_id: finish_op("no-test")).receive.failure?.try(&.code).should eq(Porting::FailureCode::CompletionRejected)
      service.complete("exact", evidence: partial.sha256, expected_revision: revision, operation_id: finish_op("no-test")).receive.failure?.try(&.code).should eq(Porting::FailureCode::CompletionRejected)

      evidence = verifier.verify("exact", profile, expected_revision: revision, check_ids: %w[mapping tests]).receive.value!
      [{Verify::Granularity::File, "tests"}, {Verify::Granularity::Case, "different-case"}].each do |granularity, selection|
        mismatch = CompletionFixture.policy(tests_granularity: granularity, tests_selection: selection)
        report = Finish::Service.new(store, verifier, mismatch, profile).check("exact", evidence: evidence.sha256).receive.value!
        findings(report, Finish::Criterion::ExecutedTest).first.status.should eq(Finish::Status::Unsupported)
      end
      empty = Finish::Service.new(store, verifier, CompletionFixture.policy(empty_sources: true), profile)
      findings(empty.check("exact", evidence: evidence.sha256).receive.value!, Finish::Criterion::Source).first.status.should eq(Finish::Status::NoEvidence)
      foreign = verifier.verify("other", profile, expected_revision: revision, check_ids: %w[mapping tests]).receive.value!
      findings(service.check("exact", evidence: foreign.sha256).receive.value!, Finish::Criterion::Verification).first.status.should eq(Finish::Status::Unmet)

      zero_profile = CompletionFixture.profile(parent, count: "0")
      zero = verifier.verify("exact", zero_profile, expected_revision: revision, check_ids: %w[mapping tests]).receive.value!
      zero_service = Finish::Service.new(store, verifier, policy, zero_profile)
      findings(zero_service.check("exact", evidence: zero.sha256).receive.value!, Finish::Criterion::ExecutedTest).first.status.should eq(Finish::Status::NoEvidence)
      findings(service.check("exact", evidence: zero.sha256).receive.value!, Finish::Criterion::Verification).first.freshness.try(&.reason).should eq(Verify::FreshnessReason::ProfileChanged)
      File.delete(File.join(parent, "target", "target"))
      freshness = findings(service.check("exact", evidence: evidence.sha256).receive.value!, Finish::Criterion::Verification).first.freshness
      freshness.try(&.reason).should eq(Verify::FreshnessReason::InputsUnavailable)
      store.read.receive.value!.revision.should eq(revision)
    end
  end
end

private def completion_uri(directory : String) : URI
  URI.new(scheme: "sqlite3", path: URI.encode_www_form(File.join(directory, Porting::SQLiteStore::DATABASE_FILENAME)))
end

private def completion_sql(directory : String, sql : String) : Nil
  DB.connect(completion_uri(directory)) { |connection| connection.exec(sql) }
end

private def sidecar_store(parent : String, revision : Porting::Revision) : Verify::SQLiteReceiptStore
  Verify::SQLiteReceiptStore.seed(File.join(parent, "receipt-store"), revision.project_id).receive.value!
end

private def verify_for_completion(verifier : Verify::Verifier, profile : Verify::Profile, revision : Porting::Revision) : Verify::Receipt
  verifier.verify("exact", profile, expected_revision: revision, check_ids: %w[mapping tests]).receive.value!
end

private def assert_uncommitted(store : Porting::SQLiteStore, service : Finish::Service, token : Porting::OperationID,
                               original : Porting::ProjectSnapshot) : Nil
  unchanged = store.read.receive.value!
  unchanged.revision.should eq(original.revision)
  unchanged.inventory.json_source.should eq(original.inventory.json_source)
  unchanged.seed_json.should eq(original.seed_json)
  store.history(token).receive.value!.should be_nil
  service.receipt(token).receive.value!.should be_nil
end

private class GuardedFixtureStore < Porting::SQLiteStore
  getter staged = Channel(Bool).new(1)
  getter proceed = Channel(Bool).new(1)

  protected def completion_checkpoint(connection : DB::Connection) : Nil
    @staged.send(true)
    select
    when @proceed.receive
    when timeout(10.seconds)
      raise "Timed out waiting to recheck completion inputs"
    end
  end
end

private def completion_wait(barrier : Channel(Bool)) : Nil
  select
  when barrier.receive
  when timeout(10.seconds)
    raise "Timed out waiting for the completion write checkpoint"
  end
end

private class CompletionProcess
  def self.build(parent : String) : String
    source = File.expand_path("../testdata/porting/completion_worker.cr", __DIR__)
    binary = File.join(parent, "completion-worker")
    output = IO::Memory.new
    status = Process.run("crystal", ["build", source, "-o", binary], output: output, error: output)
    raise "Could not compile completion process fixture: #{output}" unless status.success?
    binary
  end

  def initialize(binary : String, mode : String, parent : String, revision : Porting::Revision,
                 evidence : String, token : Porting::OperationID)
    @process = Process.new(binary, [mode, parent, revision.project_id, revision.number.to_s, evidence, token.value],
      input: Process::Redirect::Pipe, output: Process::Redirect::Pipe, error: STDERR)
  end

  def line : String
    output = Channel(String?).new(1)
    spawn do
      output.send(@process.output.gets)
    rescue IO::Error
      output.send(nil)
    end
    select
    when line = output.receive
      line || raise "Completion writer terminated before sending an outcome or checkpoint"
    when timeout(15.seconds)
      raise "Timed out waiting for completion writer"
    end
  end

  def wait : Process::Status
    @status ||= @process.wait
  end

  def stop : Process::Status
    if status = @status
      return status
    end
    unless @process.terminated?
      {% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
        @process.terminate(graceful: false)
      {% elsif flag?(:win32) %}
        @process.terminate
      {% else %}
        @process.signal(Signal::KILL)
      {% end %}
    end
    wait
  end
end

describe Porting::SQLiteStore do
  it "requires explicit opt-in and preserves v1 operations, evidence and shared operation IDs across upgrade" do
    completion_fixture(enabled: false) do |parent, directory, ledger, initial_revision|
      profile = CompletionFixture.profile(parent)
      patch = Porting::UpdatePatch.new(notes: "existing operation")
      original_token = finish_op("v1-edit")
      original = ledger.update_id("other", patch, expected_revision: initial_revision, operation_id: original_token).receive.value!
      original_history = ledger.history(original_token).receive.value!
      before = ledger.read.receive.value!
      revision = before.revision
      sidecar = sidecar_store(parent, revision)
      verifier = CompletionFixture.verifier(ledger, parent, store: sidecar)
      evidence = verify_for_completion(verifier, profile, revision)
      policy = CompletionFixture.policy
      service = Finish::Service.new(ledger, verifier, policy, profile)
      token = finish_op("completion-only")
      service.check("exact", evidence: evidence.sha256).receive.value!.ready?.should be_true
      service.dry_run_complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::CompletionUnsupported)
      service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::CompletionUnsupported)
      assert_uncommitted(ledger, service, token, before)
      DB.connect(completion_uri(directory)) { |connection| connection.query_one("PRAGMA user_version", as: Int64) }.should eq(1)

      upgraded = Porting::SQLiteStore.upgrade_for_completion(directory).receive.value!
      Porting::SQLiteStore.upgrade_for_completion(directory).receive.value!
      DB.connect(completion_uri(directory)) { |connection| connection.query_one("PRAGMA user_version", as: Int64) }.should eq(2)
      upgraded.read.receive.value!.seed_json.should eq(before.seed_json)
      upgraded.read.receive.value!.revision.should eq(revision)
      upgraded.read.receive.value!.inventory.provenance.should eq(before.inventory.provenance)
      upgraded.history(original_token).receive.value!.should eq(original_history)
      upgraded.receipt(original_token).receive.value!.should eq(original)
      upgraded.update_id("other", patch, expected_revision: initial_revision, operation_id: original_token).receive.value!.should eq(original)

      reopened_sidecar = Verify::SQLiteReceiptStore.open(File.join(parent, "receipt-store"), revision.project_id).receive.value!
      reopened_sidecar.fetch(evidence.sha256).receive.value!.try(&.sha256).should eq(evidence.sha256)
      foreign_sidecar = Verify::SQLiteReceiptStore.open(File.join(parent, "receipt-store"), "other-project").receive
      foreign_sidecar.failure?.try(&.code).should eq(Porting::FailureCode::InvalidStore)
      service = Finish::Service.new(upgraded, CompletionFixture.verifier(upgraded, parent, store: reopened_sidecar), policy, profile)
      service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: original_token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      service.dry_run_complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: original_token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      service.receipt(original_token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)

      receipt = service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.value!
      upgraded.update_id("exact", patch, expected_revision: receipt.after_revision, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      upgraded.dry_run_update_id("exact", patch, expected_revision: receipt.after_revision, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      upgraded.receipt(token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      service.complete("exact", evidence: "1" * 64, expected_revision: revision, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      Porting::UpdatePatch.decode(%({"status":"ported"})).failure?.try(&.code).should eq(Porting::FailureCode::InvalidPatch)
      corrupt = receipt.to_json.sub(receipt.policy_sha256, "2" * 64)
      DB.connect(completion_uri(directory)) do |connection|
        connection.exec("UPDATE operations SET receipt_json = ? WHERE operation_id = ?", corrupt, token.value)
      end
      service.receipt(token).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidStore)
      service.check("exact").receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidStore)
    end
  end

  it "rolls back staged rows, revision and receipt if a file changes or the sidecar disappears at the final guard" do
    completion_fixture do |parent, directory, ledger, revision|
      sidecar = sidecar_store(parent, revision)
      original = ledger.read.receive.value!
      guarded = GuardedFixtureStore.open(directory).receive.value!
      verifier = CompletionFixture.verifier(guarded, parent, store: sidecar)
      profile = CompletionFixture.profile(parent)
      evidence = verify_for_completion(verifier, profile, revision)
      service = Finish::Service.new(guarded, verifier, CompletionFixture.policy, profile)
      token = finish_op("rejected-guard")
      service.dry_run_complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.value!

      ["source/source", "target/configuration"].each do |relative|
        path = File.join(parent, relative)
        content = File.read(path)
        pending = service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token)
        completion_wait(guarded.staged)
        begin
          File.write(path, "changed during staged write")
        ensure
          guarded.proceed.send(true)
        end
        outcome = pending.receive
        outcome.failure?.try(&.code).should eq(Porting::FailureCode::CompletionRejected)
        outcome.failure?.try(&.message).to_s.should contain("inputs_changed")
        assert_uncommitted(ledger, service, token, original)
        File.write(path, content)
        service.check("exact", evidence: evidence.sha256).receive.value!.ready?.should be_true
      end

      pending = service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token)
      completion_wait(guarded.staged)
      begin
        File.rename(File.join(parent, "receipt-store"), File.join(parent, "moved-receipt-store"))
      ensure
        guarded.proceed.send(true)
      end
      pending.receive.failure?.try(&.code).should eq(Porting::FailureCode::MissingStore)
      assert_uncommitted(ledger, service, token, original)
    end
  end

  it "rolls back if the SQL history write fails and allows the same request after recovery" do
    completion_fixture do |parent, directory, ledger, revision|
      original = ledger.read.receive.value!
      verifier = CompletionFixture.verifier(ledger, parent)
      profile = CompletionFixture.profile(parent)
      evidence = verify_for_completion(verifier, profile, revision)
      token = finish_op("write-failure")
      service = Finish::Service.new(ledger, verifier, CompletionFixture.policy, profile)
      completion_sql(directory, "CREATE TRIGGER reject_completion BEFORE INSERT ON operations WHEN new.command = 'complete' BEGIN SELECT RAISE(ABORT, 'test failed write'); END")
      service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::StorageFailed)
      assert_uncommitted(ledger, service, token, original)
      completion_sql(directory, "DROP TRIGGER reject_completion")
      service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.value!.after_revision.number.should eq(1)
    end
  end

  it "recovers a spilled completion before COMMIT and retries an independently committed lost response" do
    completion_fixture do |parent, directory, ledger, initial_revision|
      binary = CompletionProcess.build(parent)
      sidecar = sidecar_store(parent, initial_revision)
      profile = CompletionFixture.profile(parent)
      verifier = CompletionFixture.verifier(ledger, parent, store: sidecar)
      notes = "x" * (4 * 1024 * 1024)
      revision = ledger.update_id("exact", Porting::UpdatePatch.new(notes: notes), expected_revision: initial_revision,
        operation_id: finish_op("large-fixture-row")).receive.value!.after_revision
      evidence = verify_for_completion(verifier, profile, revision)
      original = ledger.read.receive.value!
      token = finish_op("crashed-transaction")
      competing = finish_op("competing-transaction")

      before = CompletionProcess.new(binary, "before", parent, revision, evidence.sha256, token)
      begin
        before.line.should eq("before")
        journal = File.join(directory, Porting::SQLiteStore::DATABASE_FILENAME + "-journal")
        File.size(journal).should be > 0
        contender = CompletionProcess.new(binary, "try-once", parent, revision, evidence.sha256, competing)
        begin
          contender.line.should eq("StorageBusy")
          contender.wait.success?.should be_true
        ensure
          contender.stop
        end
        before.stop.success?.should be_false
      ensure
        before.stop
      end
      before_reopened = Porting::SQLiteStore.open(directory).receive.value!
      checking = Finish::Service.new(before_reopened, verifier, CompletionFixture.policy, profile)
      assert_uncommitted(before_reopened, checking, token, original)

      after = CompletionProcess.new(binary, "after", parent, revision, evidence.sha256, token)
      begin
        after.line.should eq("after")
        after.stop.success?.should be_false
      ensure
        after.stop
      end
      restarted = Porting::SQLiteStore.open(directory).receive.value!
      reopened = Verify::SQLiteReceiptStore.open(File.join(parent, "receipt-store"), revision.project_id).receive.value!
      restarted_service = Finish::Service.new(restarted, CompletionFixture.verifier(restarted, parent, store: reopened), CompletionFixture.policy, profile)
      restored = restarted.read.receive.value!
      restored.inventory.row?("exact").try(&.decision.recorded_status).should eq("ported")
      restored.inventory.row?("exact").try(&.decision.notes).should eq(notes)
      certificate = restarted_service.receipt(token).receive.value! || raise "Completion receipt was lost"
      certificate.after_revision.should eq(restored.revision)
      history = restarted.history(token).receive.value! || raise "Completion history was lost"
      certificate.result_sha256.should eq(Digest::SHA256.hexdigest(history.after_json))
      restarted_service.check("exact").receive.value!.ready?.should be_true
      stale = CompletionProcess.new(binary, "try-once", parent, revision, evidence.sha256, competing)
      begin
        stale.line.should eq("RevisionConflict")
        stale.wait.success?.should be_true
      ensure
        stale.stop
      end
      restarted_service.receipt(competing).receive.value!.should be_nil
      restarted_service.complete("exact", evidence: evidence.sha256, expected_revision: revision, operation_id: token).receive.value!.should eq(certificate)
    end
  end

  it "certifies a raw imported ported claim and preserves the exact legacy archive and current projection" do
    completion_fixture do |parent, _, _, _|
      archive = "# source_id\tkind\tstatus\tcrystal_refs\ttarget_symbol\ttest_refs\tnotes\r\n" +
                "# kinds=method\r\nexact\tmethod\tported\ttarget\t\ttest.sh\tlegacy review claim\r\n"
      inventory = Porting::Inventory::LegacyTSV.decode(archive, "fixture.tsv").as(Porting::Inventory::ReadSuccess).snapshot
      fields = Porting::RawJSON.object(Porting::Inventory::JSONDocument.export(inventory))
      fields["baseline"] = %({"source_revision":"legacy-pin","custom":2.3000000000000000000007})
      fields["fixture"] = %({"custom":1.00000000000000000123})
      seed = Porting::RawJSON.write_object(fields)
      ledger = Porting::SQLiteStore.seed(File.join(parent, "imported-ledger"), seed, completion: true).receive.value!
      snapshot = ledger.read.receive.value!
      snapshot.inventory.legacy_archive.should eq(archive)
      test = Finish::Link.new(Porting::Inventory::Reference.new("test", "test.sh", "legacy-tsv-cell"), "test.sh")
      target = Finish::Link.new(Porting::Inventory::Reference.new("implementation", "target", "legacy-tsv-cell"), "target")
      policy = Finish::Policy.new("exact", "1", source_paths: ["source"], targets: [target],
        requirements: [
          Finish::Requirement.new(Finish::Criterion::ReviewedMapping, "mapping", Verify::Selection.new("mapping", Verify::Granularity::Case)),
          Finish::Requirement.new(Finish::Criterion::ExecutedTest, "tests", Verify::Selection.new("tests", Verify::Granularity::Case), test),
        ])
      profile = CompletionFixture.profile(parent)
      verifier = CompletionFixture.verifier(ledger, parent)
      service = Finish::Service.new(ledger, verifier, policy, profile)
      service.check("exact").receive.value!.ready?.should be_false
      evidence = verify_for_completion(verifier, profile, snapshot.revision)
      token = finish_op("certification-of-imported-claim")
      receipt = service.complete("exact", evidence: evidence.sha256, expected_revision: snapshot.revision, operation_id: token).receive.value!
      after = ledger.read.receive.value!
      after.seed_json.should eq(seed)
      after.inventory.legacy_archive.should be_nil
      after.inventory.json_source.to_s.should contain("1.00000000000000000123")
      after.inventory.row?("exact").try(&.decision.notes).should eq("legacy review claim")
      receipt.after_ledger_sha256.should eq(after.inventory.provenance.sha256)
      service.check("exact").receive.value!.ready?.should be_true
    end
  end
end
