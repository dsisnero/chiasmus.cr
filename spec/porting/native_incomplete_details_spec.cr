require "spec"
require "../../src/porting/cli/native"

private def discovery_report(file : String, status : Porting::Discovery::Status,
                             diagnostics : Array(Porting::Discovery::Diagnostic) = [] of Porting::Discovery::Diagnostic) : Porting::Discovery::Report
  descriptor = Porting::Discovery::Descriptor.new("chiasmus.discovery", "1", "rust")
  provider = Porting::Discovery::ProviderResult.new(descriptor, status,
    [] of Porting::Discovery::Candidate, diagnostics)
  Porting::Discovery::Report.new(file, "rust", status, [provider])
end

describe Porting::CLI::Native do
  it "keeps only the failed files in incomplete discovery details" do
    span = Porting::Span.new(120, 124, 7, 2, 7, 6)
    diagnostic = Porting::Discovery::Diagnostic.new("syntax_error", "Parser recovered from syntax errors", span)
    reports = [
      discovery_report("src/good.rs", Porting::Discovery::Status::Ok),
      discovery_report("tests/data/bad.rs", Porting::Discovery::Status::Failed, [diagnostic]),
    ]

    details = Porting::CLI::Native.incomplete_details(reports)

    details["parser_mode"].as_s.should eq("tree-sitter")
    details["files"].as_i.should eq(2)
    details["items"]?.should be_nil
    failed = details["failed"].as_a
    failed.size.should eq(1)
    failed[0]["file"].as_s.should eq("tests/data/bad.rs")
    failed[0]["status"].as_s.should eq("failed")
    failed[0]["diagnostics"].as_a[0]["span"]["start_line"].as_i.should eq(7)
  end
end
