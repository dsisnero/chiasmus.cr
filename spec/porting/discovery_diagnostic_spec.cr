require "spec"
require "../../src/porting/discovery"

describe Porting::Discovery::Diagnostic do
  it "reads legacy JSON without a span or metadata" do
    original = Porting::Discovery::Diagnostic.new("example", "A diagnostic")
    legacy = %({"code":"example","message":"A diagnostic"})

    original.span.should be_nil
    original.metadata.should be_empty
    Porting::Discovery::Diagnostic.from_json(legacy).should eq(original)
    Porting::Discovery::Diagnostic.from_json(original.to_json).should eq(original)
    original.copy_with(message: "Changed").message.should eq("Changed")
  end

  it "preserves location and owns a copy of its metadata" do
    span = Porting::Discovery::Span.new(20, 25, 2, 3, 2, 8)
    metadata = {"framework" => "rspec"}
    diagnostic = Porting::Discovery::Diagnostic.new("dynamic", "Dynamic example", span: span, metadata: metadata)
    metadata.clear
    diagnostic.metadata["framework"] = "other"

    diagnostic.span.should eq(span)
    diagnostic.metadata.should eq({"framework" => "rspec"})
    round_trip = Porting::Discovery::Diagnostic.from_json(diagnostic.to_json)
    round_trip.should eq(diagnostic)
    round_trip.hash.should eq(diagnostic.hash)
  end
end
