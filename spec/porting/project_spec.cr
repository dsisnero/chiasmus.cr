require "spec"
require "../../src/porting"

private alias PortingRef = Porting::Inventory::Reference

describe Porting::UpdatePatch do
  it "keeps omission, null and empty values distinct and owns reference inputs" do
    omitted = Porting::UpdatePatch.decode(%({"status":"in_progress"})).value!
    omitted.notes.should be_a(Porting::Omitted)
    omitted.references.should be_a(Porting::Omitted)
    omitted.status.should eq(Porting::WorkflowStatus::InProgress)
    Porting::UpdatePatch.decode(%({"status":"skipped","notes":"not needed"})).value!.status.should eq(Porting::WorkflowStatus::Skipped)
    Porting::UpdatePatch.decode(%({"status":"intentional_divergence","notes":"different"})).value!.status.should eq(Porting::WorkflowStatus::IntentionalDivergence)

    clear = Porting::UpdatePatch.decode(%({"notes":null,"references":null})).value!
    clear.notes.should be_nil
    clear.references.should be_nil

    empty = Porting::UpdatePatch.decode(%({"notes":"","references":[]})).value!
    empty.notes.should eq("")
    empty.references.should eq([] of PortingRef)

    reference = PortingRef.new("test", "spec/example_spec.cr", "path")
    references = [reference]
    patch = Porting::UpdatePatch.new(references: references)
    references.clear
    patch.references.as(Array(PortingRef)).clear
    patch.references.should eq([reference])
  end

  it "rejects identity, baseline, decision, evidence, invalid and repeated fields" do
    invalid = [
      %({}), %([]), %({"notes":false}), %({"notes":"a","notes":"b"}),
      %({"notes":"a"} []), %({"status":null}), %({"status":"ported"}),
      %({"status":"invented"}), %({"id":"new"}), %({"rename":"new"}),
      %({"baseline":{}}), %({"decision":{"rationale":"made up"}}),
      %({"evidence":[]}), %({"references":{}}),
      %({"references":[{"role":"test","locator":"x","scheme":"path","unknown":null}]}),
      %({"references":[{"role":"test","role":"test","locator":"x","scheme":"path"}]}),
      %({"references":[{"role":"evidence","locator":"x","scheme":"receipt"}]}),
      %({"references":[{"role":"test","locator":"x","scheme":""}]}),
    ]
    invalid.each do |input|
      Porting::UpdatePatch.decode(input).failure?.try(&.code).should eq(Porting::FailureCode::InvalidPatch), input
    end
  end

  it "canonicalizes the typed request without conflating distinct inputs" do
    revision = Porting::Revision.new("fixture-project", 4_i64)
    operation = Porting::OperationID.new("edit-1")
    first = Porting::UpdatePatch.decode(%({"notes":"n","references":[{"role":"test","locator":"x","scheme":"path"}]})).value!
    second = Porting::UpdatePatch.decode(%({"references":[{"scheme":"path","locator":"x","role":"test"}],"notes":"n"})).value!
    digest = Porting::UpdateRequest.new("exact-id", first, revision, operation).sha256
    digest.should eq(Porting::UpdateRequest.new("exact-id", second, revision, operation).sha256)
    digest.should_not eq(Porting::UpdateRequest.new("Exact-id", first, revision, operation).sha256)
    digest.should_not eq(Porting::UpdateRequest.new("exact-id", first, Porting::Revision.new("other", 4_i64), operation).sha256)

    variants = [%({"status":"partial"}), %({"status":"partial","notes":null}), %({"status":"partial","notes":""}),
                %({"status":"partial","references":null}), %({"status":"partial","references":[]})]
    variants.map do |patch|
      Porting::UpdateRequest.new("exact-id", Porting::UpdatePatch.decode(patch).value!, revision, operation).sha256
    end.uniq.size.should eq(variants.size)
  end

  it "rejects an invalid enum value constructed programmatically" do
    patch = Porting::UpdatePatch.new(status: Porting::WorkflowStatus.new(99))
    failure = expect_raises(Porting::ProjectError) { patch.validate! }
    failure.failure.code.should eq(Porting::FailureCode::InvalidPatch)
  end
end
