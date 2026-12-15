require "spec"
require "../../src/porting/sqlite"

private JSON_SEED = <<-JSON
  {
    "schema_version":1,
    "kinds":["method"],
    "baseline":{"source_revision":"commit-a","source_manifest_sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                "parser_mode":"fixture","private_number":1.230000000000000000000000007E-42},
    "scope":{"include_paths":["src"],"custom":-0.000e+03},
    "aliases":[{"legacy_id":"from-alias","target_id":"Row-A","provenance":"approved","rank":0.99}],
    "rows":[
      {"id":"Row-A","subject":{"kind":"method","custom":2.0000000000000004},"decision":{"recorded_status":"missing","private":-0.0},
       "references":[{"role":"implementation","locator":"src/original.cr","scheme":"path","private":7.000000000000000037},
                     {"role":"evidence","locator":"prior-receipt","scheme":"claim","private":4.000000000000000004}],
       "proof_claim":{"values":[2.300000000000000000000007,3e-45]}},
      {"id":"row-a","subject":{"kind":"method"},"decision":{"recorded_status":"ported","notes":"old claim"}},
      {"id":"skip","subject":{"kind":"method"},"decision":{"recorded_status":"skipped","rationale":"reviewed skip"}}
    ],
    "custom":{"large_decimal":1.234567890123456789,"power":1e+004}
  }
  JSON

private def sqlite_fixture(&)
  base = ENV["PORTING_SQLITE_TEST_TMPDIR"]? || Dir.tempdir
  directory = File.join(base, "porting sqlite % + #{Random::Secure.hex(8)}")
  Dir.mkdir(directory)
  yield directory
ensure
  remove_fixture(directory) if directory && Dir.exists?(directory)
end

private def remove_fixture(path : String) : Nil
  if File.info?(path, follow_symlinks: false).try(&.type.directory?)
    Dir.each_child(path) { |entry| remove_fixture(File.join(path, entry)) }
    Dir.delete(path)
  else
    # macOS may delete an AppleDouble companion when its base file is removed.
    File.delete?(path)
  end
end

private def seed_store(directory : String, content : String = JSON_SEED) : Porting::SQLiteStore
  Porting::SQLiteStore.seed(directory, content).receive.value!
end

private def patch(content : String) : Porting::UpdatePatch
  Porting::UpdatePatch.decode(content).value!
end

private def operation(name : String) : Porting::OperationID
  Porting::OperationID.new(name)
end

private class SQLiteWorker
  def self.build(directory : String) : String
    source = File.expand_path("../testdata/porting/sqlite_worker.cr", __DIR__)
    name = {% if flag?(:win32) %} "worker.exe" {% else %} "worker" {% end %}
    binary = File.join(directory, name)
    output = IO::Memory.new
    status = Process.run("crystal", ["build", source, "-o", binary], output: output, error: output)
    raise "Could not compile SQLite process fixture: #{output}" unless status.success?
    binary
  end

  def initialize(binary : String, mode : String, path : String, revision : Porting::Revision, id : String, token : Porting::OperationID)
    @process = Process.new(binary, [mode, path, revision.project_id, revision.number.to_s, id, token.value],
      input: Process::Redirect::Pipe, output: Process::Redirect::Pipe, error: STDERR)
  end

  def line : String
    answer = Channel(String?).new(1)
    spawn do
      answer.send(@process.output.gets)
    rescue IO::Error
      answer.send(nil)
    end
    select
    when value = answer.receive
      value || raise "SQLite fixture terminated before sending its checkpoint or outcome"
    when timeout(15.seconds)
      raise "Timed out waiting for SQLite fixture checkpoint or outcome"
    end
  end

  def continue : Nil
    @process.input.puts("continue")
    @process.input.flush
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
  it "requires an explicit new directory on seed and an initialized database on open" do
    sqlite_fixture do |parent|
      path = File.join(parent, "ledger")
      Porting::SQLiteStore.open("relative").receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidConfiguration)
      Porting::SQLiteStore.open(path).receive.failure?.try(&.code).should eq(Porting::FailureCode::MissingStore)
      File.exists?(path).should be_false
      Porting::SQLiteStore.seed(path, "invalid").receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidSeed)
      Porting::SQLiteStore.seed(path, %({"schema_version":1,"rows":[]})).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidSeed)
      File.exists?(path).should be_false
      Dir.mkdir(path)
      database = File.join(path, Porting::SQLiteStore::DATABASE_FILENAME)
      Porting::SQLiteStore.open(path).receive.failure?.try(&.code).should eq(Porting::FailureCode::UninitializedStore)
      File.exists?(database).should be_false
      File.write(database, "")
      File.size(database).should eq(0)
      Porting::SQLiteStore.open(path).receive.failure?.try(&.code).should eq(Porting::FailureCode::UninitializedStore)
      File.size(database).should eq(0)
      Porting::SQLiteStore.seed(path, JSON_SEED).receive.failure?.try(&.code).should eq(Porting::FailureCode::StoreExists)
      File.size(database).should eq(0)
      store = seed_store(File.join(parent, "new-store"))
      store.read.receive.value!.seed_json.should eq(JSON_SEED)
      store.read.receive.value!.revision.number.should eq(0_i64)
    end
  end

  it "creates missing parent directories for a new store" do
    sqlite_fixture do |parent|
      directory = File.join(parent, "nested", "deeper", "project")
      store = seed_store(directory)
      Dir.exists?(directory).should be_true
      store.read.receive.value!.seed_json.should eq(JSON_SEED)
    end
  end

  it "previews the exact raw change and commits the row, revision, history and digest together" do
    sqlite_fixture do |parent|
      path = File.join(parent, "ledger")
      store = seed_store(path)
      initial = store.read.receive.value!
      id = operation("inspect-first")
      change = patch(%({"notes":"","status":"in_progress","references":[{"role":"implementation","locator":"src/original.cr","scheme":"path"},{"role":"test","locator":"spec/example_spec.cr","scheme":"path"}]}))
      preview = store.dry_run_update_id("Row-A", change, expected_revision: initial.revision, operation_id: id).receive.value!
      preview.after_revision.number.should eq(1_i64)
      JSON.parse(preview.after_json)["decision"]["notes"].as_s.should eq("")
      store.read.receive.value!.revision.should eq(initial.revision)
      store.receipt(id).receive.value!.should be_nil
      store.history(id).receive.value!.should be_nil

      receipt = store.update_id("Row-A", change, expected_revision: initial.revision, operation_id: id).receive.value!
      receipt.before_revision.should eq(initial.revision)
      receipt.after_revision.should eq(preview.after_revision)
      receipt.operation_id.should eq(id)
      receipt.id.should eq("Row-A")
      receipt.request_version.should eq(Porting::UpdateRequest::DIGEST_VERSION)
      receipt.request_sha256.should eq(Porting::UpdateRequest.new("Row-A", change, initial.revision, id).sha256)
      receipt.policy_sha256.should eq(Porting::UpdatePatch::POLICY_SHA256)
      receipt.baseline_sha256.should eq(Digest::SHA256.hexdigest(Porting::RawJSON.object(JSON_SEED)["baseline"]))
      receipt.result_sha256.should eq(Digest::SHA256.hexdigest(preview.after_json))

      reopened = Porting::SQLiteStore.open(path).receive.value!
      reopened.history(id).receive.value!.should eq(preview)
      reopened.receipt(id).receive.value!.should eq(receipt)
      current = reopened.read.receive.value!
      current.revision.should eq(receipt.after_revision)
      current.seed_json.should eq(JSON_SEED)
      current.inventory.rows.map(&.id).should eq(["Row-A", "row-a", "skip"])
      current.inventory.resolve?("from-alias").try(&.id).should eq("Row-A")
      current.inventory.row?("row-a").try(&.decision.recorded_status).should eq("ported")
      current.inventory.row?("skip").try(&.decision.recorded_status).should eq("skipped")
      current.inventory.row?("Row-A").try(&.decision.recorded_status).should eq("in_progress")
      raw = Porting::Inventory::JSONDocument.export(current.inventory)
      %w[1.230000000000000000000000007E-42 -0.000e+03 2.0000000000000004 -0.0 7.000000000000000037
        4.000000000000000004 2.300000000000000000000007 3e-45 1.234567890123456789 1e+004].each do |number|
        raw.should contain(number)
      end
      current.inventory.row?("Row-A").try(&.references.map(&.locator)).should eq(["prior-receipt", "src/original.cr", "spec/example_spec.cr"])
    end
  end

  it "returns the original operation after unrelated updates and rejects ID and revision conflicts" do
    sqlite_fixture do |parent|
      store = seed_store(File.join(parent, "project"))
      original = store.read.receive.value!.revision
      other = seed_store(File.join(parent, "other-project")).read.receive.value!.revision
      other.number.should eq(original.number)
      change = patch(%({"notes":null}))
      token = operation("first")
      wrong_project = store.update_id("Row-A", change, expected_revision: other, operation_id: token).receive
      wrong_project.failure?.try(&.code).should eq(Porting::FailureCode::RevisionConflict)
      wrong_project.failure?.try(&.current_revision).should eq(original)
      %w[from-alias ROW-A missing].each do |id|
        missing = store.update_id(id, change, expected_revision: original, operation_id: token).receive
        missing.failure?.try(&.code).should eq(Porting::FailureCode::MissingID)
        missing.failure?.try(&.current_revision).should eq(original)
      end
      store.update_id("", change, expected_revision: original, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidID)
      store.update_id("Row-A", change, expected_revision: original, operation_id: operation(" ")).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidOperationID)
      store.update_id("Row-A", Porting::UpdatePatch.new, expected_revision: original, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidPatch)
      store.receipt(token).receive.value!.should be_nil

      first = store.update_id("Row-A", change, expected_revision: original, operation_id: token).receive.value!
      first_history = store.history(token).receive.value!
      other_token = operation("other-row")
      store.update_id("row-a", change, expected_revision: original, operation_id: other_token).receive.failure?.try(&.code).should eq(Porting::FailureCode::RevisionConflict)
      store.dry_run_update_id("row-a", change, expected_revision: original, operation_id: other_token).receive.failure?.try(&.current_revision).should eq(first.after_revision)
      second = store.update_id("row-a", change, expected_revision: first.after_revision, operation_id: other_token).receive.value!
      store.update_id("Row-A", change, expected_revision: original, operation_id: token).receive.value!.should eq(first)
      store.dry_run_update_id("Row-A", change, expected_revision: original, operation_id: token).receive.value!.should eq(first_history)
      store.update_id("Row-A", change, expected_revision: first.after_revision, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      store.update_id("Row-A", patch(%({"notes":""})), expected_revision: original, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      store.update_id("row-a", change, expected_revision: original, operation_id: token).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
      current = store.read.receive.value!
      current.revision.should eq(second.after_revision)
      current.inventory.row?("Row-A").try(&.field?("decision")).try(&.["notes"]?).should eq(JSON::Any.new(nil))
      current.inventory.row?("row-a").try(&.decision.recorded_status).should eq("ported")

      %w[row-a skip].each do |id|
        rejected = store.update_id(id, patch(%({"status":"missing"})), expected_revision: current.revision, operation_id: operation("replace-claim")).receive
        rejected.failure?.try(&.code).should eq(Porting::FailureCode::ForbiddenTransition)
      end
      store.read.receive.value!.revision.should eq(current.revision)
    end
  end

  it "requires rationale for non-work statuses and allows documentation references" do
    sqlite_fixture do |parent|
      store = seed_store(File.join(parent, "project"))
      revision = store.read.receive.value!.revision
      no_notes = store.update_id("Row-A", patch(%({"status":"skipped"})), expected_revision: revision,
        operation_id: operation("skip-no-notes")).receive
      no_notes.failure?.try(&.code).should eq(Porting::FailureCode::InvalidPatch)
      no_docs = store.update_id("Row-A", patch(%({"status":"intentional_divergence","notes":"ignored upstream API"})),
        expected_revision: revision, operation_id: operation("diverge-no-docs")).receive
      no_docs.failure?.try(&.code).should eq(Porting::FailureCode::InvalidPatch)

      skipped = store.update_id("Row-A", patch(%({"status":"skipped","notes":"not part of the Crystal API"})),
        expected_revision: revision, operation_id: operation("skip-with-notes")).receive.value!
      current = store.read.receive.value!
      current.inventory.row?("Row-A").try(&.decision.recorded_status).should eq("skipped")
      current.inventory.row?("Row-A").try(&.decision.notes).should eq("not part of the Crystal API")
      reopened = store.update_id("Row-A", patch(%({"status":"missing"})), expected_revision: current.revision,
        operation_id: operation("reopen-skipped")).receive
      reopened.failure?.try(&.code).should eq(Porting::FailureCode::ForbiddenTransition)
      skipped.after_revision.should eq(current.revision)

      divergent_store = seed_store(File.join(parent, "other"))
      revision = divergent_store.read.receive.value!.revision
      divergent = patch(%({"status":"intentional_divergence","notes":"Crystal differs by design",
                          "references":[{"role":"documentation","locator":"docs/divergences.md","scheme":"path"}]}))
      divergent_store.update_id("Row-A", divergent, expected_revision: revision,
        operation_id: operation("diverge-with-docs")).receive.value!
      current = divergent_store.read.receive.value!
      current.inventory.row?("Row-A").try(&.decision.recorded_status).should eq("intentional_divergence")
      current.inventory.row?("Row-A").not_nil!.references.map(&.role).should contain("documentation")
    end
  end

  it "preserves immutable TSV archive and its exact original claims after editing the projection" do
    sqlite_fixture do |parent|
      archive = "# source_id\tkind\tstatus\tcrystal_refs\tnotes\tcustom\r\n# kinds=method\r\nexact-id\tmethod\tmissing\t-\t old note \t extra \r\n"
      imported = Porting::Inventory::LegacyTSV.decode(archive, "fixture.tsv").as(Porting::Inventory::ReadSuccess).snapshot
      source = Porting::Inventory::JSONDocument.export(imported)
      store = seed_store(File.join(parent, "legacy-store"), source)
      initial = store.read.receive.value!
      initial.inventory.legacy_archive.should eq(archive)
      store.update_id("exact-id", patch(%({"notes":"new note","references":null})),
        expected_revision: initial.revision, operation_id: operation("legacy-edit")).receive.value!

      current = store.read.receive.value!
      current.seed_json.should eq(source)
      current.inventory.row?("exact-id").try(&.decision.notes).should eq("new note")
      current.inventory.row?("exact-id").try(&.field?("references")).should eq(JSON::Any.new(nil))
      current.inventory.legacy_archive.should be_nil
      seed = Porting::Inventory::JSONDocument.decode(current.seed_json, "seed.json").as(Porting::Inventory::ReadSuccess).snapshot
      seed.legacy_archive.should eq(archive)
      seed.row?("exact-id").try(&.legacy_columns).should eq(["exact-id", "method", "missing", "-", " old note ", " extra "])
      seed.row?("exact-id").try(&.decision.notes).should eq(" old note ")
    end
  end

  it "rolls back an SQLite write failure after the pending row and revision writes" do
    sqlite_fixture do |parent|
      path = File.join(parent, "project")
      store = seed_store(path)
      initial = store.read.receive.value!
      database = File.join(path, Porting::SQLiteStore::DATABASE_FILENAME)
      uri = URI.new(scheme: "sqlite3", path: URI.encode_www_form(database))
      DB.connect(uri) do |connection|
        connection.exec "CREATE TRIGGER reject_operation BEFORE INSERT ON operations BEGIN SELECT RAISE(ABORT, 'operation write failed'); END"
      end
      token = operation("retry-after-failure")
      change = patch(%({"notes":"new note","status":"partial"}))
      failed = store.update_id("Row-A", change, expected_revision: initial.revision, operation_id: token).receive
      failed.failure?.try(&.code).should eq(Porting::FailureCode::StorageFailed)
      (failed.failure?.try(&.message) || "").should contain("operation write failed")

      reopened = Porting::SQLiteStore.open(path).receive.value!
      after_failure = reopened.read.receive.value!
      after_failure.revision.should eq(initial.revision)
      after_failure.inventory.json_source.should eq(initial.inventory.json_source)
      reopened.receipt(token).receive.value!.should be_nil
      reopened.history(token).receive.value!.should be_nil
      DB.connect(uri) { |connection| connection.exec "DROP TRIGGER reject_operation" }
      receipt = reopened.update_id("Row-A", change, expected_revision: initial.revision, operation_id: token).receive.value!
      receipt.after_revision.number.should eq(1_i64)
      reopened.read.receive.value!.inventory.row?("Row-A").try(&.decision.recorded_status).should eq("partial")
    end
  end

  it "delivers overlapping fiber requests once and preserves project snapshots" do
    sqlite_fixture do |parent|
      store = seed_store(File.join(parent, "project"))
      original = store.read.receive.value!.revision
      token = operation("concurrent-identical")
      change = patch(%({"status":"in_progress"}))
      first = store.update_id("Row-A", change, expected_revision: original, operation_id: token)
      second = store.update_id("Row-A", change, expected_revision: original, operation_id: token)
      read = store.read

      receipt = first.receive.value!
      second.receive.value!.should eq(receipt)
      first.receive?.should be_nil
      second.receive?.should be_nil
      snapshot = read.receive.value!
      if snapshot.revision == original
        snapshot.inventory.row?("Row-A").try(&.decision.recorded_status).should eq("missing")
      else
        snapshot.revision.should eq(receipt.after_revision)
        snapshot.inventory.row?("Row-A").try(&.decision.recorded_status).should eq("in_progress")
      end

      first = store.update_id("Row-A", change, expected_revision: receipt.after_revision, operation_id: operation("writer-a"))
      second = store.update_id("row-a", patch(%({"notes":"new claim note"})), expected_revision: receipt.after_revision,
        operation_id: operation("writer-b"))
      outcomes = [first.receive, second.receive]
      outcomes.count(&.success?).should eq(1)
      outcomes.compact_map(&.failure?).map(&.code).should eq([Porting::FailureCode::RevisionConflict])
      store.read.receive.value!.revision.number.should eq(2_i64)
    end
  end

  it "serializes independent writers and recovers abrupt termination before and after commit" do
    sqlite_fixture do |parent|
      worker = SQLiteWorker.build(parent)
      path = File.join(parent, "project")
      store = seed_store(path)
      original = store.read.receive.value!.revision
      committed = operation("held-writer")
      blocked = operation("separate-writer")

      first = SQLiteWorker.new(worker, "before", path, original, "Row-A", committed)
      begin
        first.line.should eq("before")
        store.read.receive.value!.revision.should eq(original)
        store.receipt(committed).receive.value!.should be_nil
        store.history(committed).receive.value!.should be_nil
        second = SQLiteWorker.new(worker, "try-once", path, original, "row-a", blocked)
        begin
          second.line.should eq("StorageBusy")
          second.wait.success?.should be_true
        ensure
          second.stop
        end
        first.continue
        receipt = Porting::UpdateReceipt.from_json(first.line)
        first.wait.success?.should be_true
        receipt.after_revision.number.should eq(1_i64)
      ensure
        first.stop
      end

      stale = SQLiteWorker.new(worker, "try-once", path, original, "row-a", blocked)
      begin
        stale.line.should eq("RevisionConflict")
        stale.wait.success?.should be_true
      ensure
        stale.stop
      end
      store.receipt(blocked).receive.value!.should be_nil
      revision = store.read.receive.value!.revision

      interrupted = operation("interrupted-before")
      before = SQLiteWorker.new(worker, "before-spill", path, revision, "Row-A", interrupted)
      begin
        before.line.should eq("before")
        journal = File.join(path, Porting::SQLiteStore::DATABASE_FILENAME + "-journal")
        File.size(journal).should be > 0
        before.stop.success?.should be_false
      ensure
        before.stop
      end
      recovered = Porting::SQLiteStore.open(path).receive.value!
      prior = recovered.read.receive.value!
      prior.revision.should eq(revision)
      prior.inventory.row?("Row-A").try(&.decision.notes).should eq(committed.value)
      recovered.receipt(interrupted).receive.value!.should be_nil
      recovered.history(interrupted).receive.value!.should be_nil
      recovered.update_id("Row-A", Porting::UpdatePatch.new(notes: "retry"), expected_revision: revision,
        operation_id: interrupted).receive.value!.after_revision.number.should eq(2_i64)

      lost = operation("interrupted-after")
      revision = recovered.read.receive.value!.revision
      after = SQLiteWorker.new(worker, "after", path, revision, "Row-A", lost)
      begin
        after.line.should eq("after")
        after.stop.success?.should be_false
      ensure
        after.stop
      end
      restarted = Porting::SQLiteStore.open(path).receive.value!
      restored = restarted.read.receive.value!
      restored.revision.number.should eq(3_i64)
      restored.inventory.row?("Row-A").try(&.decision.notes).should eq(lost.value)
      original_receipt = restarted.receipt(lost).receive.value! || raise "Committed receipt was lost"
      history = restarted.history(lost).receive.value! || raise "Committed history was lost"
      original_receipt.after_revision.should eq(restored.revision)
      original_receipt.result_sha256.should eq(Digest::SHA256.hexdigest(history.after_json))
      restarted.update_id("row-a", patch(%({"notes":"later change"})), expected_revision: restored.revision,
        operation_id: operation("after-restart")).receive.value!.after_revision.number.should eq(4_i64)
      restarted.update_id("Row-A", Porting::UpdatePatch.new(notes: lost.value), expected_revision: revision,
        operation_id: lost).receive.value!.should eq(original_receipt)
      restarted.read.receive.value!.revision.number.should eq(4_i64)
    end
  end
end
