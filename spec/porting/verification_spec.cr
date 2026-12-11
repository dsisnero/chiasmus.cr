require "spec"
require "file_utils"
require "../../src/porting"
require "../../src/porting/verification/process"

private alias Verification = Porting::Verification

private class VerificationProject
  @revision = Atomic(Int64).new(0)

  def advance : Nil
    @revision.add(1)
  end

  def read : Channel(Porting::Outcome(Porting::ProjectSnapshot))
    json = %({"schema_version":1,"baseline":{"source_revision":"upstream"},"rows":[{"id":"Exact","subject":{"kind":"method"},"decision":{"recorded_status":"ported"}}]})
    parsed = Porting::Inventory::JSONDocument.decode(json, "fixture").as(Porting::Inventory::ReadSuccess)
    snapshot = Porting::ProjectSnapshot.new(Porting::Revision.new("fixture", @revision.get), parsed.snapshot, json)
    response = Channel(Porting::Outcome(Porting::ProjectSnapshot)).new(1)
    response.send(Porting::Outcome(Porting::ProjectSnapshot).new(snapshot))
    response.close
    response
  end
end

private class VerificationFixture
  getter source : String
  getter target : String
  getter project = VerificationProject.new
  getter store = Verification::MemoryReceiptStore.new
  getter verifier : Verification::Verifier

  def initialize(@directory : String, runner : Verification::Runner)
    @source = File.join(@directory, "source root")
    @target = File.join(@directory, "target root")
    Dir.mkdir(@source)
    Dir.mkdir(@target)
    File.write(File.join(@source, "definition.rb"), "upstream\n")
    File.write(File.join(@target, "implementation.cr"), "target\n")
    File.write(File.join(@target, "settings"), "settings\n")
    @verifier = Verification::Verifier.new(-> { @project.read }, runner,
      @store, work_directory: @directory)
  end

  def self.open(runner : Verification::Runner = Verification::ProcessRunner.new(max_concurrency: 1), &)
    directory = File.join(Dir.tempdir, "porting-verification-#{Random::Secure.hex(8)}")
    Dir.mkdir(directory, 0o700)
    yield new(directory, runner)
  ensure
    FileUtils.rm_r(directory) if directory && Dir.exists?(directory)
  end

  def profile(script : String, *, name : String = "profile", tool_version : String = "sh-fixture-v1",
              executable : String = "/bin/sh", timeout : Time::Span = 3.seconds,
              output_limit : Int32 = 4096) : Verification::Profile
    File.write(File.join(@target, "focused test.sh"), script)
    selection = Verification::Selection.new("focused", Verification::Granularity::Case)
    check = Verification::Check.new("parity", Verification::Tool.new(executable, tool_version),
      [Verification::Argument.new("focused test.sh"), Verification::Argument.new("definition.rb", Verification::Root::Source),
       Verification::Argument.new("space and $literal")],
      [selection], environment: {"DECLARED" => "yes"}, timeout: timeout, output_limit: output_limit)
    inputs = [
      Verification::Input.new(Verification::Root::Source, Verification::InputRole::Source, "definition.rb"),
      Verification::Input.new(Verification::Root::Target, Verification::InputRole::Target, "implementation.cr"),
      Verification::Input.new(Verification::Root::Target, Verification::InputRole::Test, "focused test.sh"),
      Verification::Input.new(Verification::Root::Target, Verification::InputRole::Configuration, "settings"),
    ]
    Verification::Profile.new(name, "1", @source, @target, inputs, [check])
  end

  def run(profile : Verification::Profile, cancellation : Verification::Cancellation = Verification::Cancellation.new)
    revision = @project.read.receive.value!.revision
    @verifier.verify("Exact", profile, expected_revision: revision, check_ids: ["parity"], cancellation: cancellation).receive.value!
  end
end

private TEST_PASS   = %q({"version":1,"tests":[{"id":"focused","collected":1,"executed":1,"passed":1,"skipped":0}]})
private TEST_EMPTY  = %q({"version":1,"tests":[{"id":"focused","collected":0,"executed":0,"passed":0,"skipped":0}]})
private TEST_SKIPS  = %q({"version":1,"tests":[{"id":"focused","collected":2,"executed":1,"passed":1,"skipped":1}]})
private TEST_SCRIPT = <<-SH
  [ "$(readlink "$0" 2>/dev/null)" = "" ] || exit 20
  [ "$(cat "$1")" = "upstream" ] || exit 21
  [ "$(cat "implementation.cr")" = "target" ] || exit 22
  [ "$2" = 'space and $literal' ] || exit 23
  [ "$DECLARED" = "yes" ] || exit 24
  [ -z "${PORTING_VERIFY_UNDECLARED+x}" ] || exit 25
  printf '%s\n' '#{TEST_PASS}'
  SH

private class VerificationBarrierRunner < Verification::Runner
  getter fingerprint : String
  getter started = Channel(Verification::Invocation).new(1)
  getter release = Channel(Bool).new(1)

  def initialize
    @runner = Verification::ProcessRunner.new
    @fingerprint = @runner.fingerprint
  end

  def run(invocation : Verification::Invocation, cancellation : Verification::Cancellation) : Channel(Verification::Execution)
    @started.send(invocation)
    @release.receive
    @runner.run(invocation, cancellation)
  end
end

describe Verification::Verifier do
  it "runs an explicit selection in copied roots with literal argv and a cleared environment" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      profile = fixture.profile(TEST_SCRIPT)
      ENV["PORTING_VERIFY_UNDECLARED"] = "host value"
      begin
        receipt = fixture.run(profile)
      ensure
        ENV.delete("PORTING_VERIFY_UNDECLARED")
      end

      receipt.evidence?.should be_true
      receipt.id.should eq("Exact")
      receipt.checks.first.collection.first.executed.should eq(1)
      receipt.checks.first.invocation.argv.last.should eq("space and $literal")
      receipt.checks.first.invocation.working_directory.should_not eq(fixture.target)
      receipt.inputs.files.size.should eq(4)
      receipt.inputs.tools.first.version.should eq("sh-fixture-v1")
      receipt.inputs.baseline_sha256.should_not eq(Digest::SHA256.hexdigest(""))
      fixture.verifier.freshness(receipt.sha256, profile).receive.value!.fresh?.should be_true
      persisted = fixture.store.fetch(receipt.sha256).receive.value! || raise "Missing receipt"
      persisted.to_json.should eq(receipt.to_json)

      receipt.checks.clear
      receipt.inputs.files.clear
      receipt.checks.first.invocation.argv.clear
      receipt.checks.size.should eq(1)
      receipt.inputs.files.size.should eq(4)
      receipt.checks.first.invocation.argv.size.should eq(3)
    end
  end

  it "rejects exit-zero without exact positive selected execution and preserves failing status" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      scripts = [
        {"exit 0", Verification::CheckStatus::CollectionUnknown},
        {"printf '%s\\n' '{}'", Verification::CheckStatus::CollectionInvalid},
        {"printf '%s\\n' '#{TEST_PASS.gsub("focused", "other")}'", Verification::CheckStatus::CollectionInvalid},
        {"printf '%s\\n' '#{TEST_PASS.sub(%("skipped":0), %("skipped":0,"skipped":0))}'", Verification::CheckStatus::CollectionInvalid},
        {"printf '%s\\n' '#{TEST_PASS.sub(%("skipped":0), %("skipped":0,"extra":1))}'", Verification::CheckStatus::CollectionInvalid},
        {"printf '%s\\n' '#{TEST_PASS.sub(%("collected":1), %("collected":900))}'", Verification::CheckStatus::CollectionInvalid},
        {"printf '%s\\n' '#{TEST_EMPTY}'", Verification::CheckStatus::CollectionEmpty},
        {"printf '%s\\n' '#{TEST_SKIPS}'", Verification::CheckStatus::SelectionFailed},
        {"printf '%s\\n' '#{TEST_PASS}'; exit 2", Verification::CheckStatus::ExecutionFailed},
      ]
      scripts.each do |script, status|
        receipt = fixture.run(fixture.profile(script))
        receipt.checks.first.status.should eq(status)
        receipt.evidence?.should be_false
      end
    end
  end

  it "invalidates receipts on source, target, test, configuration, profile, tool and ledger changes" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      tool_file = File.join(fixture.target, "runner")
      File.write(tool_file, "#!/bin/sh\nexec /bin/sh \"$@\"\n", perm: 0o700)
      profile = fixture.profile(TEST_SCRIPT, executable: tool_file)
      receipt = fixture.run(profile)
      receipt.evidence?.should be_true

      [{fixture.source, "definition.rb"}, {fixture.target, "implementation.cr"},
       {fixture.target, "settings"}, {fixture.target, "focused test.sh"}].each do |root, name|
        path = File.join(root, name)
        original = File.read(path)
        File.write(path, "changed")
        fixture.verifier.freshness(receipt.sha256, profile).receive.value!.reason.should eq(Verification::FreshnessReason::InputsChanged)
        File.write(path, original)
      end
      other_profile = fixture.profile(TEST_SCRIPT, name: "other", executable: tool_file)
      fixture.verifier.freshness(receipt.sha256, other_profile).receive.value!.reason.should eq(Verification::FreshnessReason::ProfileChanged)

      File.open(tool_file, "a") { |io| io.puts("# tool changed") }
      fixture.verifier.freshness(receipt.sha256, profile).receive.value!.reason.should eq(Verification::FreshnessReason::ToolChanged)
      fixture.project.advance
      fixture.verifier.freshness(receipt.sha256, profile).receive.value!.reason.should eq(Verification::FreshnessReason::LedgerChanged)
    end
  end

  it "checks ID, revision and all declared paths before executing" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      profile = fixture.profile("exit 20")
      revision = fixture.project.read.receive.value!.revision
      failure = fixture.verifier.verify("exact", profile, expected_revision: revision, check_ids: ["parity"]).receive.failure?
      failure.try(&.code).should eq(Porting::FailureCode::MissingID)
      fixture.project.advance
      failure = fixture.verifier.verify("Exact", profile, expected_revision: revision, check_ids: ["parity"]).receive.failure?
      failure.try(&.code).should eq(Porting::FailureCode::RevisionConflict)
      revision = fixture.project.read.receive.value!.revision
      File.delete(File.join(fixture.target, "settings"))
      failure = fixture.verifier.verify("Exact", profile, expected_revision: revision, check_ids: ["parity"]).receive.failure?
      failure.try(&.code).should eq(Porting::FailureCode::MissingVerificationInput)
    end
  end

  it "drains bounded output concurrently and rejects truncated collection" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      script = <<-SH
        /usr/bin/yes "stderr" | /usr/bin/head -c 131072 >&2 &
        /usr/bin/yes "stdout" | /usr/bin/head -c 131072
        wait
        printf '%s\n' '#{TEST_PASS}'
        SH
      result = fixture.run(fixture.profile(script, output_limit: 256)).checks.first
      result.status.should eq(Verification::CheckStatus::CollectionInvalid)
      result.stdout.content.bytesize.should eq(256)
      result.stderr.content.bytesize.should eq(256)
      result.stdout.truncated?.should be_true
      result.stderr.truncated?.should be_true
    end
  end

  it "bounds a timed-out command even when descendants retain its output pipes" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      script = <<-SH
        /bin/sleep 30 &
        printf '%s\n' "$!"
        wait
        SH
      start = Time.instant
      result = fixture.run(fixture.profile(script, timeout: 750.milliseconds)).checks.first
      result.status.should eq(Verification::CheckStatus::TimedOut)
      result.stdout.content.strip.to_i.should be > 0
      start.elapsed.should be < 5.seconds
    end
  end

  it "reports process startup failure and a canceled queued invocation" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      executable = File.join(fixture.target, "invalid-interpreter")
      File.write(executable, "#!/missing/interpreter\n", perm: 0o700)
      profile = fixture.profile("exit 20", executable: executable)
      fixture.run(profile).checks.first.status.should eq(Verification::CheckStatus::StartFailed)
      cancellation = Verification::Cancellation.new
      cancellation.cancel
      fixture.run(profile, cancellation).checks.first.status.should eq(Verification::CheckStatus::Cancelled)
    end
  end

  it "cleans up descendants after their leader exits normally" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      script = <<-SH
        /bin/sleep 30 &
        printf '%s\n' "$!" >&2
        printf '%s\n' '#{TEST_PASS}'
        SH
      receipt = fixture.run(fixture.profile(script))
      receipt.evidence?.should be_true
      receipt.checks.first.stderr.content.strip.to_i.should be > 0
    end
  end

  it "does not accept a receipt whose captured ledger revision became stale during execution" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    runner = VerificationBarrierRunner.new
    VerificationFixture.open(runner) do |fixture|
      profile = fixture.profile(TEST_SCRIPT)
      revision = fixture.project.read.receive.value!.revision
      response = fixture.verifier.verify("Exact", profile, expected_revision: revision, check_ids: ["parity"])
      invocation = select
      when started = runner.started.receive
        started
      when timeout(5.seconds)
        raise "Verification did not reach its process barrier"
      end
      File.read(File.join(invocation.working_directory, "implementation.cr")).should eq("target\n")
      fixture.project.advance
      File.write(File.join(fixture.target, "implementation.cr"), "new target\n")
      runner.release.send(true)
      receipt = response.receive.value!
      receipt.checks.first.status.should eq(Verification::CheckStatus::Passed)
      receipt.stability.reason.should eq(Verification::FreshnessReason::LedgerChanged)
      receipt.evidence?.should be_false
      fixture.verifier.freshness(receipt.sha256, profile).receive.value!.reason.should eq(Verification::FreshnessReason::LedgerChanged)
    end
  end

  it "rejects undeclared selection, directory traversal and empty or symlink inputs" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    VerificationFixture.open do |fixture|
      profile = fixture.profile(TEST_SCRIPT)
      checks = profile.select(["parity"])
      revision = fixture.project.read.receive.value!.revision
      outcome = fixture.verifier.verify("Exact", profile, expected_revision: revision, check_ids: [] of String).receive
      outcome.failure?.try(&.code).should eq(Porting::FailureCode::InvalidVerification)

      escaping = Verification::Input.new(Verification::Root::Source, Verification::InputRole::Source, "../escaped")
      expect_raises(Porting::ProjectError) do
        Verification::Profile.new("test", "1", fixture.source, fixture.target, profile.inputs + [escaping], checks)
      end.failure.code.should eq(Porting::FailureCode::InvalidVerification)

      Dir.mkdir(File.join(fixture.target, "empty"))
      empty = Verification::Input.new(Verification::Root::Target, Verification::InputRole::Test, "empty")
      invalid = Verification::Profile.new("test", "1", fixture.source, fixture.target, profile.inputs + [empty], checks)
      fixture.verifier.verify("Exact", invalid, expected_revision: revision,
        check_ids: ["parity"]).receive.failure?.try(&.code).should eq(Porting::FailureCode::MissingVerificationInput)

      File.symlink(fixture.source, File.join(fixture.target, "escape"))
      symlink = Verification::Input.new(Verification::Root::Target, Verification::InputRole::Test, "escape/definition.rb")
      invalid = Verification::Profile.new("test", "1", fixture.source, fixture.target, profile.inputs + [symlink], checks)
      fixture.verifier.verify("Exact", invalid, expected_revision: revision,
        check_ids: ["parity"]).receive.failure?.try(&.code).should eq(Porting::FailureCode::VerificationInputFailed)
    end
  end

  it "cancels a running process group and a second request waiting for its slot" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    running_script = <<-SH
      /bin/sleep 30 &
      printf '%s\n' "$!"
      printf '%s\n' "$!" > "$1"
      wait
      SH
    runner = Verification::ProcessRunner.new(max_concurrency: 1)
    VerificationFixture.open(runner) do |fixture|
      active_marker = File.join(fixture.source, "active")
      queued_marker = File.join(fixture.source, "queued")
      selection = [Verification::Selection.new("focused", Verification::Granularity::Case)]
      active = Verification::Invocation.new("active", "/bin/sh", fixture.target, ["-c", running_script, "test", active_marker],
        {} of String => String, selection, 10.seconds, 1024)
      queued = Verification::Invocation.new("queued", "/bin/sh", fixture.target, ["-c", %q(printf 'bad' > "$1"), "test", queued_marker],
        {} of String => String, selection, 10.seconds, 1024)
      active_cancellation = Verification::Cancellation.new
      queued_cancellation = Verification::Cancellation.new
      active_response = runner.run(active, active_cancellation)
      deadline = Time.instant + 5.seconds
      until File.info?(active_marker).try(&.size.positive?)
        raise "Process never reached its readiness marker" if Time.instant >= deadline

        sleep 5.milliseconds
      end
      queued_response = runner.run(queued, queued_cancellation)
      Fiber.yield
      queued_cancellation.cancel
      queued_response.receive.status.should eq(Verification::ProcessStatus::Cancelled)
      File.exists?(queued_marker).should be_false
      active_cancellation.cancel
      response = active_response.receive
      response.status.should eq(Verification::ProcessStatus::Cancelled)
      response.stdout.content.strip.to_i.should be > 0
      response.diagnostic.should be_nil

      control = runner.run(queued, Verification::Cancellation.new).receive
      control.exit_code.should eq(0)
      File.read(queued_marker).should eq("bad")
    ensure
      active_cancellation.try(&.cancel)
      queued_cancellation.try(&.cancel)
    end
  end

  it "rejects invalid check enum, duplicate ID, environment, deadline and output settings" do
    tool = Verification::Tool.new("/bin/sh", "test")
    selection = Verification::Selection.new("id", Verification::Granularity::Case)
    bad_selection = Verification::Selection.new("id", Verification::Granularity.new(99))
    argv = [] of Verification::Argument
    [
      -> { Verification::Check.new("id", tool, argv, [bad_selection]) },
      -> { Verification::Check.new("id", tool, argv, [selection, selection]) },
      -> { Verification::Check.new("id", tool, argv, [selection], environment: {"A=B" => "v"}) },
      -> { Verification::Check.new("id", tool, argv, [selection], timeout: Time::Span.zero) },
      -> { Verification::Check.new("id", tool, argv, [selection], output_limit: 0) },
    ].each do |build_check|
      expect_raises(Porting::ProjectError) { build_check.call }.failure.code.should eq(Porting::FailureCode::InvalidVerification)
    end
  end
end
