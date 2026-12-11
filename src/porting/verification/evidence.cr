require "base64"
require "digest/sha256"

module Porting::Verification
  # Reported process and selected-test outcomes.
  enum CheckStatus
    Passed
    StartFailed
    ExecutionFailed
    TimedOut
    Cancelled
    Unsupported
    CollectionUnknown
    CollectionInvalid
    CollectionEmpty
    SelectionFailed
  end

  # Machine stdout from a trusted collector contains one versioned JSON object,
  # with exactly one count record per declared selection. Diagnostics use stderr.
  record Collection, id : String, collected : Int64, executed : Int64, passed : Int64, skipped : Int64 do
    VERSION = 1
    include JSON::Serializable
    include JSON::Serializable::Strict

    private record Report, version : Int32, tests : Array(Collection) do
      include JSON::Serializable
      include JSON::Serializable::Strict
    end

    def self.parse(capture : Capture, selections : Array(Selection)) : {CheckStatus, Array(Collection)}
      empty = [] of Collection
      return {CheckStatus::CollectionInvalid, empty} if capture.truncated?
      text = capture.content
      return {CheckStatus::CollectionUnknown, empty} if text.blank?
      return {CheckStatus::CollectionInvalid, empty} unless text.valid_encoding?

      # Reject duplicate fields independently of the framework decoder.
      fields = RawJSON.object(text)
      RawJSON.array(fields["tests"]).each { |test| RawJSON.object(test) }
      report = Report.from_json(text)
      unless report.version == VERSION && report.tests.map(&.id).sort! == selections.map(&.id).sort! &&
             report.tests.all?(&.valid?)
        return {CheckStatus::CollectionInvalid, empty}
      end

      status = if report.tests.any?(&.executed.zero?)
                 CheckStatus::CollectionEmpty
               elsif report.tests.all? { |test| test.passed == test.executed && test.skipped.zero? }
                 CheckStatus::Passed
               else
                 CheckStatus::SelectionFailed
               end
      {status, report.tests}
    rescue JSON::ParseException | KeyError | ArgumentError | ProjectError | Base64::Error
      {CheckStatus::CollectionInvalid, [] of Collection}
    end

    def valid? : Bool
      @collected >= 0 && @executed >= 0 && @executed <= @collected &&
        @passed >= 0 && @passed <= @executed && @skipped == @collected - @executed
    end
  end

  # Base64 preserves bounded raw samples, including invalid UTF-8 and NUL.
  struct Capture
    include JSON::Serializable
    getter base64 : String
    getter? truncated : Bool

    def initialize(content : String = "", @truncated : Bool = false)
      @base64 = Base64.strict_encode(content)
    end

    def content : String
      String.new(Base64.decode(@base64))
    end

    def valid?(limit : Int32) : Bool
      return false if limit <= 0 || @base64.bytesize > 4_i64 * ((limit.to_i64 + 2) // 3)

      decoded = content
      decoded.bytesize <= limit && Base64.strict_encode(decoded) == @base64
    rescue Base64::Error
      false
    end
  end

  # The actual command, arguments, environment and selection sent to a runner.
  class Invocation
    include JSON::Serializable
    @argv : Array(String)
    @environment : Hash(String, String)
    @selections : Array(Selection)
    getter check_id : String
    getter executable : String
    getter working_directory : String
    getter timeout_nanoseconds : Int64
    getter output_limit : Int32

    def initialize(@check_id : String, @executable : String, @working_directory : String, argv : Array(String),
                   environment : Hash(String, String), selections : Array(Selection), timeout : Time::Span,
                   @output_limit : Int32)
      @argv = argv.dup
      @environment = environment.dup
      @selections = selections.dup
      @timeout_nanoseconds = timeout.total_nanoseconds.to_i64
    end

    def argv : Array(String)
      @argv.dup
    end

    def environment : Hash(String, String)
      @environment.dup
    end

    def selections : Array(Selection)
      @selections.dup
    end

    def timeout : Time::Span
      @timeout_nanoseconds.nanoseconds
    end
  end

  # A runner reports process behavior. The verification service interprets
  # successful exits through the configured collection protocol.
  enum ProcessStatus
    Exited
    StartFailed
    ExecutionFailed
    TimedOut
    Cancelled
    Unsupported
  end

  # Bounded process samples and status before applying collection policy.
  record Execution,
    status : ProcessStatus,
    stdout : Capture = Capture.new,
    stderr : Capture = Capture.new,
    exit_code : Int32? = nil,
    exit_signal : Int32? = nil,
    diagnostic : String? = nil do
    include JSON::Serializable
  end

  # A close-only signal shared by callers, queued jobs and running commands.
  class Cancellation
    getter signal = Channel(Bool).new

    def cancel : Nil
      @signal.close
    end

    def cancelled? : Bool
      @signal.closed?
    end
  end

  # Explicitly selected execution capability. Fingerprints are SHA-256 values.
  abstract class Runner
    abstract def fingerprint : String
    abstract def run(invocation : Invocation, cancellation : Cancellation) : Channel(Execution)
  end

  # An invocation and its observed, policy-interpreted result.
  class CheckResult
    include JSON::Serializable
    @collection : Array(Collection)
    getter status : CheckStatus
    getter execution : Execution
    getter invocation : Invocation

    def initialize(@invocation : Invocation, @execution : Execution)
      @status, @collection = case @execution.status
                             in .exited?
                               if @execution.exit_code == 0 && @execution.exit_signal.nil? && @execution.diagnostic.nil?
                                 Collection.parse(stdout, @invocation.selections)
                               else
                                 {CheckStatus::ExecutionFailed, [] of Collection}
                               end
                             in .execution_failed? then {CheckStatus::ExecutionFailed, [] of Collection}
                             in .start_failed?     then {CheckStatus::StartFailed, [] of Collection}
                             in .timed_out?        then {CheckStatus::TimedOut, [] of Collection}
                             in .cancelled?        then {CheckStatus::Cancelled, [] of Collection}
                             in .unsupported?      then {CheckStatus::Unsupported, [] of Collection}
                             end
    end

    def collection : Array(Collection)
      @collection.dup
    end

    def consistent? : Bool
      limit = @invocation.output_limit
      return false unless stdout.valid?(limit) && stderr.valid?(limit)

      expected = self.class.new(@invocation, @execution)
      @status == expected.status && @collection == expected.collection
    end

    delegate stdout, stderr, to: @execution
  end

  # The first observed reason a receipt cannot certify the current snapshot.
  enum FreshnessReason
    Fresh
    MissingReceipt
    LedgerChanged
    ProfileChanged
    ToolChanged
    InputsChanged
    InputsUnavailable
  end

  # Read-only assessment of an existing receipt against its current inputs.
  record Freshness, reason : FreshnessReason, diagnostic : String? = nil do
    include JSON::Serializable

    def fresh? : Bool
      @reason.fresh?
    end
  end

  # A historical record of one verification attempt and its observed inputs.
  class Receipt
    VERSION = 1
    include JSON::Serializable
    include JSON::Serializable::Strict
    @checks : Array(CheckResult)

    getter version : Int32
    getter id : String
    getter revision : Revision
    getter inputs : Fingerprints
    getter stability : Freshness
    getter recorded_at : Time

    def initialize(@id : String, @revision : Revision, @inputs : Fingerprints, checks : Array(CheckResult),
                   @stability : Freshness, recorded_at : Time)
      @version = VERSION
      @checks = checks.dup
      @recorded_at = Time.unix(recorded_at.to_unix)
    end

    def checks : Array(CheckResult)
      @checks.dup
    end

    def sha256 : String
      Digest::SHA256.hexdigest(to_json)
    end

    # Evidence also needs a current freshness check before it can be adopted.
    def evidence? : Bool
      @stability.fresh? && consistent? && @checks.all?(&.status.passed?)
    end

    def consistent? : Bool
      return false if @version != VERSION || @id.blank? || @revision.project_id.blank? || @revision.number < 0

      ids = @checks.map(&.invocation.check_id)
      tool_ids = @inputs.tools.map(&.check_id)
      return false if ids.empty? || ids.uniq != ids || ids != tool_ids.first(ids.size)
      return false if @stability.fresh? && ids != tool_ids

      @checks.all?(&.consistent?)
    rescue ArgumentError | Base64::Error
      false
    end
  end

  # An append-only store for immutable, content-addressed verification receipts.
  abstract class ReceiptStore
    abstract def append(receipt : Receipt) : Channel(Outcome(Receipt))
    abstract def fetch(sha256 : String) : Channel(Outcome(Receipt?))
  end

  # Explicitly ephemeral storage, useful to evaluate runners without a native
  # database. Restart-safe consumers choose a durable adapter.
  class MemoryReceiptStore < ReceiptStore
    @receipts = {} of String => Receipt
    @lock = Mutex.new

    def append(receipt : Receipt) : Channel(Outcome(Receipt))
      deliver(Receipt) { @lock.synchronize { @receipts[receipt.sha256] ||= receipt } }
    end

    def fetch(sha256 : String) : Channel(Outcome(Receipt?))
      deliver(Receipt?) { @lock.synchronize { @receipts[sha256]? } }
    end

    private def deliver(type : T.class, &work : -> T) : Channel(Outcome(T)) forall T
      channel = Channel(Outcome(T)).new(1)
      channel.send(Outcome(T).new(work.call))
      channel.close
      channel
    end
  end
end
