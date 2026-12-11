require "spec"
require "../../src/porting/sqlite"
require "../../src/porting/verification/process"
require "../../src/porting/verification/sqlite"

private alias Verification = Porting::Verification

private def receipt_fixture(&)
  parent = File.join(ENV["PORTING_SQLITE_TEST_TMPDIR"]? || Dir.tempdir, "porting receipt % + #{Random::Secure.hex(8)}")
  Dir.mkdir(parent, 0o700)
  yield parent
ensure
  remove_receipt_fixture(parent) if parent
end

private def remove_receipt_fixture(path : String) : Nil
  if File.info?(path, follow_symlinks: false).try(&.directory?)
    Dir.each_child(path) { |child| remove_receipt_fixture(File.join(path, child)) }
    Dir.delete(path)
  else
    File.delete?(path)
  end
end

private def receipt_seed(parent : String) : Porting::SQLiteStore
  ledger = File.join(parent, "ledger")
  json = %({"schema_version":1,"baseline":{"source_revision":"rev"},"rows":[{"id":"exact","subject":{"kind":"method"},"decision":{"recorded_status":"ported"}}]})
  Porting::SQLiteStore.seed(ledger, json).receive.value!
end

private def receipt_profile(parent : String) : Verification::Profile
  source = File.join(parent, "upstream")
  target = File.join(parent, "port")
  Dir.mkdir(source)
  Dir.mkdir(target)
  File.write(File.join(source, "upstream"), "source")
  File.write(File.join(target, "port"), "target")
  File.write(File.join(target, "test"), <<-SH)
    printf '%s\n' '{"version":1,"tests":[{"id":"test","collected":2,"executed":2,"passed":2,"skipped":0}]}'
    SH
  inputs = [
    Verification::Input.new(Verification::Root::Source, Verification::InputRole::Source, "upstream"),
    Verification::Input.new(Verification::Root::Target, Verification::InputRole::Target, "port"),
    Verification::Input.new(Verification::Root::Target, Verification::InputRole::Test, "test"),
  ]
  selection = Verification::Selection.new("test", Verification::Granularity::File)
  check = Verification::Check.new("checks", Verification::Tool.new("/bin/sh", "test-sh"),
    [Verification::Argument.new("test", Verification::Root::Target)], [selection])
  Verification::Profile.new("one", "1", source, target, inputs, [check])
end

describe Verification::SQLiteReceiptStore do
  it "requires explicit initialization without migrating an M6 ledger and rejects a future schema" do
    receipt_fixture do |parent|
      ledger = receipt_seed(parent)
      project_id = ledger.read.receive.value!.revision.project_id
      ledger_path = File.join(parent, "ledger")
      receipt_path = File.join(parent, "receipts")
      Verification::SQLiteReceiptStore.open(ledger_path, project_id).receive.failure?.try(&.code).should eq(Porting::FailureCode::UninitializedStore)
      Verification::SQLiteReceiptStore.seed(ledger_path, project_id).receive.failure?.try(&.code).should eq(Porting::FailureCode::StoreExists)
      Verification::SQLiteReceiptStore.open(receipt_path, project_id).receive.failure?.try(&.code).should eq(Porting::FailureCode::MissingStore)
      Verification::SQLiteReceiptStore.seed(receipt_path, project_id).receive.value!
      Verification::SQLiteReceiptStore.open(receipt_path, "foreign").receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidStore)

      uri = URI.new(scheme: "sqlite3", path: URI.encode_www_form(File.join(receipt_path, Verification::SQLiteReceiptStore::DATABASE_FILENAME)))
      DB.connect(uri) { |connection| connection.query("PRAGMA user_version = 2", &.move_next) }
      Verification::SQLiteReceiptStore.open(receipt_path, project_id).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidStore)
      ledger.read.receive.value!.revision.number.should eq(0)
      File.exists?(File.join(ledger_path, Verification::SQLiteReceiptStore::DATABASE_FILENAME)).should be_false
    end
  end

  it "preserves exact evidence across independent SQLite connections and a process restart" do
    pending! "Unix process groups are unsupported on this platform" unless Verification::ProcessRunner.supported?
    receipt_fixture do |parent|
      ledger = receipt_seed(parent)
      revision = ledger.read.receive.value!.revision
      receipt_path = File.join(parent, "receipts")
      store = Verification::SQLiteReceiptStore.seed(receipt_path, revision.project_id).receive.value!
      profile = receipt_profile(parent)
      runner = Verification::ProcessRunner.new
      verifier = Verification::Verifier.new(ledger, runner, store, work_directory: parent)
      jobs = Array.new(2) { verifier.verify("exact", profile, expected_revision: revision, check_ids: ["checks"]) }
      receipts = jobs.map(&.receive.value!)
      receipts.all?(&.evidence?).should be_true
      ledger.read.receive.value!.revision.should eq(revision)

      receipt = receipts.first
      store.append(receipt).receive.value!.sha256.should eq(receipt.sha256)
      imported = Verification::Receipt.from_json(receipt.to_json.sub(TEST_RECORDED_STATUS, TEST_MISMATCHED_STATUS))
      store.append(imported).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidStore)
      malformed_output = receipt.to_json.sub(receipt.checks.first.stdout.base64, "!!!!")
      store.append(Verification::Receipt.from_json(malformed_output)).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidStore)
      foreign = Verification::SQLiteReceiptStore.seed(File.join(parent, "foreign"), "other").receive.value!
      foreign.append(receipt).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidStore)

      source = File.expand_path("../testdata/porting/verification_worker.cr", __DIR__)
      binary = File.join(parent, "receipt-reader")
      compiler_output = IO::Memory.new
      compile = Process.run("crystal", ["build", source, "-o", binary], output: compiler_output, error: compiler_output)
      raise "Could not compile receipt reader: #{compiler_output}" unless compile.success?
      stdout = IO::Memory.new
      stdout_status = Process.run(binary, [receipt_path, revision.project_id, receipt.sha256], output: stdout, error: STDERR)
      stdout_status.success?.should be_true
      stdout.to_s.chomp.should eq(receipt.to_json)

      opened = Verification::SQLiteReceiptStore.open(receipt_path, revision.project_id).receive.value!
      restarted = Verification::Verifier.new(ledger, runner, opened, work_directory: parent)
      restarted.freshness(receipt.sha256, profile).receive.value!.fresh?.should be_true
      patch = Porting::UpdatePatch.decode(%({"notes":"ordinary edit"})).value!
      ledger.update_id("exact", patch, expected_revision: revision, operation_id: Porting::OperationID.new("edit")).receive.value!
      restarted.freshness(receipt.sha256, profile).receive.value!.reason.should eq(Verification::FreshnessReason::LedgerChanged)
    end
  end
end

private TEST_RECORDED_STATUS   = %("status":"passed")
private TEST_MISMATCHED_STATUS = %("status":"execution_failed")
