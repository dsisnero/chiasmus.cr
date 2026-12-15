require "spec"
require "../../src/porting/sqlite"

private PLAN_SEED = <<-JSON
  {
    "schema_version":1,
    "kinds":["method"],
    "baseline":{"source_revision":"commit-a","source_manifest_sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","parser_mode":"fixture"},
    "rows":[
      {"id":"Row-A","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}},
      {"id":"Row-B","subject":{"kind":"method"},"decision":{"recorded_status":"partial"}}
    ]
  }
  JSON

private def plan_fixture(&)
  base = ENV["PORTING_SQLITE_TEST_TMPDIR"]? || Dir.tempdir
  directory = File.join(base, "porting plan #{Random::Secure.hex(8)}")
  Dir.mkdir(directory)
  yield directory
ensure
  remove_plan_fixture(directory) if directory && Dir.exists?(directory)
end

private def remove_plan_fixture(path : String) : Nil
  if File.info?(path, follow_symlinks: false).try(&.type.directory?)
    Dir.each_child(path) { |entry| remove_plan_fixture(File.join(path, entry)) }
    Dir.delete(path)
  else
    File.delete?(path)
  end
end

private def plan_request(json : String) : Porting::PlanDocument::Request
  Porting::PlanDocument::Request.decode(json).value!
end

describe "SQLite plan overlay" do
  it "initializes additively, leaves ledger revision untouched and updates plan independently" do
    plan_fixture do |parent|
      store = Porting::SQLiteStore.seed(File.join(parent, "project"), PLAN_SEED).receive.value!
      before = store.read.receive.value!
      store.plan_read.receive.failure?.try(&.code).should eq(Porting::FailureCode::PlanUnsupported)

      initialized = store.plan_init.receive.value!
      initialized.revision.number.should eq(0)
      initialized.focus.should eq("")
      initialized.items.should be_empty
      store.read.receive.value!.revision.should eq(before.revision)

      request = plan_request(%({
        "version":1,"operation_id":"plan-1",
        "expected_revision":{"project_id":"#{before.revision.project_id}","number":0},
        "dry_run":false,
        "patch":{"focus":"Focus A","add":[{"row_id":"Row-A","text":"do a"},{"text":"cross task"}]}
      }))
      preview = store.plan_dry_run(request).receive.value!
      store.plan_read.receive.value!.revision.number.should eq(0)
      store.plan_receipt(Porting::OperationID.new("plan-1")).receive.value!.should be_nil

      receipt = store.plan_update(request).receive.value!
      receipt.before_revision.number.should eq(0)
      receipt.after_revision.number.should eq(1)
      store.plan_read.receive.value!.items.map(&.row_id).should eq(["Row-A", nil])
      store.read.receive.value!.revision.should eq(before.revision)
      store.history(Porting::OperationID.new("plan-1")).receive.value!.should be_nil

      retried = store.plan_update(request).receive.value!
      retried.should eq(receipt)
      store.plan_history(Porting::OperationID.new("plan-1")).receive.value!.not_nil!.after_revision.number.should eq(1)

      # A ledger row update still uses the unchanged ledger revision and succeeds.
      patch = Porting::UpdatePatch.decode(%({"status":"in_progress"})).value!
      store.update_id("Row-A", patch, expected_revision: before.revision,
        operation_id: Porting::OperationID.new("row-1")).receive.value!
      store.read.receive.value!.revision.number.should eq(1)
      store.plan_read.receive.value!.revision.number.should eq(1)

      stale = plan_request(%({
        "version":1,"operation_id":"plan-2",
        "expected_revision":{"project_id":"#{before.revision.project_id}","number":0},
        "patch":{"focus":"stale"}
      }))
      store.plan_update(stale).receive.failure?.try(&.code).should eq(Porting::FailureCode::RevisionConflict)
      conflict = plan_request(%({
        "version":1,"operation_id":"plan-1",
        "expected_revision":{"project_id":"#{before.revision.project_id}","number":0},
        "patch":{"focus":"different"}
      }))
      store.plan_update(conflict).receive.failure?.try(&.code).should eq(Porting::FailureCode::OperationConflict)
    end
  end

  it "validates row references and supports update, remove, order, seed and export" do
    plan_fixture do |parent|
      store = Porting::SQLiteStore.seed(File.join(parent, "project"), PLAN_SEED).receive.value!
      initialized = store.plan_init.receive.value!
      project_id = initialized.revision.project_id

      missing = plan_request(%({
        "version":1,"operation_id":"missing",
        "expected_revision":{"project_id":"#{project_id}","number":0},
        "patch":{"add":[{"row_id":"Missing"}]}
      }))
      store.plan_update(missing).receive.failure?.try(&.code).should eq(Porting::FailureCode::MissingID)

      first = plan_request(%({
        "version":1,"operation_id":"add",
        "expected_revision":{"project_id":"#{project_id}","number":0},
        "patch":{"focus":"F","add":[{"row_id":"Row-A"},{"row_id":"Row-B"}]}
      }))
      store.plan_update(first).receive.value!.after_revision.number.should eq(1)
      duplicate = plan_request(%({
        "version":1,"operation_id":"dup",
        "expected_revision":{"project_id":"#{project_id}","number":1},
        "patch":{"add":[{"row_id":"Row-A"}]}
      }))
      store.plan_update(duplicate).receive.failure?.try(&.code).should eq(Porting::FailureCode::InvalidPatch)

      second = plan_request(%({
        "version":1,"operation_id":"edit",
        "expected_revision":{"project_id":"#{project_id}","number":1},
        "patch":{"update":[{"id":"item-1","text":"edited"}],"remove":["item-2"],"add":[{"text":"task"}]}
      }))
      store.plan_update(second).receive.value!.after_revision.number.should eq(2)
      state = store.plan_read.receive.value!
      state.items.map(&.id).should eq(["item-1", "item-3"])
      state.items.first.text.should eq("edited")

      export = Porting::PlanDocument::Export.new(state.revision.number, state.focus, state.items)
      seeded = store.plan_seed(export.to_json).receive.value!
      seeded.revision.should eq(state.revision)
      seeded.items.should eq(state.items)

      bad_seed = store.plan_seed(%({"version":1,"revision":1,"focus":"x","items":[{"id":"item-1","row_id":"Nope","text":""}]})).receive
      bad_seed.failure?.try(&.code).should eq(Porting::FailureCode::MissingID)
    end
  end
end
