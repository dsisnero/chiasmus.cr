require "spec"
require "../../src/porting"

private alias PlanDocument = Porting::PlanDocument

describe Porting::PlanDocument do
  it "decodes a strict plan mutation request and rejects unknown or empty patches" do
    valid = %({"version":1,"operation_id":"plan-1","expected_revision":{"project_id":"p","number":0},"dry_run":true,"patch":{"focus":"Next","add":[{"row_id":"Row-A","text":"action"}]}})
    request = PlanDocument::Request.decode(valid).value!
    request.operation_id.value.should eq("plan-1")
    request.expected_revision.should eq(Porting::Revision.new("p", 0))
    request.dry_run?.should be_true
    request.patch.focus.should eq("Next")

    invalid = [
      %({"version":2,"operation_id":"plan-1","expected_revision":{"project_id":"p","number":0},"patch":{"focus":"x"}}),
      %({"version":1,"operation_id":"plan-1","expected_revision":{"project_id":"p","number":0},"patch":{}}),
      %({"version":1,"operation_id":"plan-1","expected_revision":{"project_id":"p","number":0},"patch":{"focus":"x","unknown":1}}),
      %({"version":1,"operation_id":"plan-1","expected_revision":{"project_id":"p","number":0},"patch":{"focus":"line\\nbreak"}}),
      %({"version":1,"operation_id":"plan-1","expected_revision":{"project_id":"p","number":-1},"patch":{"focus":"x"}}),
    ]
    invalid.each do |input|
      PlanDocument::Request.decode(input).failure?.should_not be_nil
    end
  end

  it "applies add, update, remove and order patches without duplicating row facts" do
    snapshot = Porting::Inventory::JSONDocument.decode(%({"schema_version":1,"rows":[
      {"id":"Row-A","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}},
      {"id":"Row-B","subject":{"kind":"method"},"decision":{"recorded_status":"partial"}}
    ]}), "fixture").as(Porting::Inventory::ReadSuccess).snapshot
    revision = Porting::Revision.new("project", 0)
    state = PlanDocument::State.new(revision, "Start", [] of PlanDocument::Item)

    add = PlanDocument::Patch.decode(%({"focus":"Focus A","add":[{"row_id":"Row-A","text":"do a"}],"add":[]}))
    # Duplicate JSON keys in the fixture above are invalid; use a single add below.
    add.failure?.should_not be_nil

    first = PlanDocument::Patch.decode(%({"focus":"Focus A","add":[{"row_id":"Row-A","text":"do a"},{"row_id":"Row-B"}]})).value!
    after_first = first.apply(state, snapshot)
    after_first.focus.should eq("Focus A")
    after_first.items.map(&.row_id).should eq(["Row-A", "Row-B"])
    after_first.items.map(&.id).should eq(["item-1", "item-2"])

    second = PlanDocument::Patch.decode(%({"update":[{"id":"item-1","text":"changed"}],"add":[{"text":"cross-cutting"}],"order":["item-1","item-3","item-2"]})).value!
    after_second = second.apply(after_first, snapshot)
    after_second.items.map(&.id).should eq(["item-1", "item-3", "item-2"])
    after_second.items.first.text.should eq("changed")
    after_second.items[1].row_id.should be_nil

    third = PlanDocument::Patch.decode(%({"remove":["item-3"],"update":[{"id":"item-2","text":null}]})).value!
    after_third = third.apply(after_second, snapshot)
    after_third.items.map(&.id).should eq(["item-1", "item-2"])
    after_third.items[1].text.should eq("")
  end

  it "round-trips the committed plan export" do
    state = PlanDocument::State.new(Porting::Revision.new("project", 2), "Focus",
      [PlanDocument::Item.new("item-1", "Row-A", "action")])
    export = PlanDocument::Export.new(state.revision.number, state.focus, state.items)
    decoded = PlanDocument::Export.decode(export.to_json).value!
    decoded.revision.should eq(2)
    decoded.focus.should eq("Focus")
    decoded.items.should eq(state.items)
  end
end
