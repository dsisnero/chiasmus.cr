require "porting"

{% for namespace in %w[Chiasmus Crig MCP TreeSitter DB SQLite3 LibSQLite3 LibPortingSpawn] %}
  {% if @top_level.has_constant?(namespace) %}
    {% raise "Forbidden Porting dependency: #{namespace.id}" %}
  {% end %}
{% end %}
{% for name in %w[ProcessRunner SQLiteReceiptStore] %}
  {% if Porting::Verification.has_constant?(name) %}
    {% raise "Forbidden transitive Porting verification adapter: #{name.id}" %}
  {% end %}
{% end %}

rules = Porting::Rules::RuleSet.from_yaml(<<-YAML)
  source_language: java
  target_language: crystal
  source:
    strip_prefix: [PD]
  renames:
    - source: Document
      target: PDFFile
  consolidate:
    - source: Font*
      target: load_font
  reviewer: maintainer
  YAML

roundtrip = Porting::Rules::RuleSet.from_yaml(rules.to_yaml)
raise "YAML round trip lost rule languages" unless roundtrip.source_language == "java" && roundtrip.target_language == "crystal"
raise "YAML round trip lost reviewer metadata" unless roundtrip.yaml_unmapped["reviewer"].as_s == "maintainer"

normalizer = Porting::Rules::Normalizer.new(roundtrip)
source = Porting::Rules::Normalizer::Side::Source
target = Porting::Rules::Normalizer::Side::Target
raise "Rename rule failed" unless normalizer.canonical_with_basis(source, "pdf.PDDocument") == {"pdf_file", "renamed"}
raise "Consolidation rule failed" unless normalizer.canonical_with_basis(source, "pdf.PDFontFamily") == {"load_font", "consolidated"}
raise "Target normalization failed" unless normalizer.canonical(target, "Pdf::PDFFile") == "pdf_file"
raise "Qualified name normalization failed" unless Porting::Naming.normalized_key("PDF::GetURL") == "pdf.get_url"

module ConsumerDiscovery
  include Porting::Discovery

  class TestProvider < Augmenter(Tuple(String, Int32))
    def descriptor : Descriptor
      Descriptor.new("consumer.tests", "1", "fixture")
    end

    def discover(context : Context(Tuple(String, Int32))) : AugmentationResult
      name, length = context.root
      span = Span.new(0, length, 1, 0, 1, length)
      AugmentationResult.new(Status::Ok, [Candidate.new(name, span, metadata: context.options)])
    end
  end

  def self.verify : Nil
    registry = Registry(Tuple(String, Int32)).new([TestProvider.new])
    context = Context(Tuple(String, Int32)).new({"example", 7}, "example", "fixture.test", "fixture", "fixture", {"mode" => "static"})
    report = Coordinator(Tuple(String, Int32)).new(registry).discover_tests(context)
    decoded = Report.from_json(report.to_json)
    raise "Test discovery failed" unless decoded.status.ok? && decoded.file_path == "fixture.test"
    candidate = decoded.candidates.first
    raise "Discovery candidate changed" unless candidate.name == "example" && candidate.span == Span.new(0, 7, 1, 0, 1, 7)
    raise "Discovery metadata changed" unless candidate.metadata["mode"] == "static"
  end
end

ConsumerDiscovery.verify

module ConsumerInventory
  include Porting::Inventory

  def self.verify : Nil
    text = "# kinds=class\r\nExample::class::Example\tclass\tpending-review\t-\tnotes\r\n"
    read = LegacyTSV.decode(text, "example.tsv").as(ReadSuccess)
    snapshot = read.snapshot
    row = snapshot.row?("Example::class::Example") || raise "Inventory row lookup failed"
    raise "Inventory decision changed" unless row.decision.recorded_status == "pending-review"
    raise "Inventory kind declaration changed" unless snapshot.schema.declared_kinds == ["class"]
    encoded = JSONDocument.export(snapshot)
    imported = JSONDocument.decode(encoded, "example.json").as(ReadSuccess).snapshot
    raise "Inventory archive changed" unless LegacyTSV.export(imported) == text
  end
end

ConsumerInventory.verify

patch = Porting::UpdatePatch.decode(%({"notes":null,"status":"partial"})).value!
revision = Porting::Revision.new("fixture-project", 0_i64)
operation = Porting::OperationID.new("consumer-operation")
request = Porting::UpdateRequest.new("fixture", patch, revision, operation)
change = request.changeset(%({"id":"fixture","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}}), revision)
raise "Portable update lost explicit null" unless JSON.parse(change.after_json)["decision"]["notes"].raw.nil?
raise "Portable update failed to advance revision" unless change.after_revision == Porting::Revision.new("fixture-project", 1_i64)
raise "Portable update lost its request digest" unless request.receipt(change, "fixture-baseline").request_sha256 == request.sha256

module ConsumerReconciliation
  include Porting::Reconciliation

  def self.verify(rules : Porting::Rules::RuleSet) : Nil
    source = Snapshot.new([Entity.new("fixture-source", "run", "method", "demo.java", signature: "() -> int")])
    target = Snapshot.new([Entity.new("fixture-target", "run", "method", "demo.cr", signature: "() -> int")])
    inventory = Porting::Inventory::JSONDocument.decode(<<-JSON, "fixture.json").as(Porting::Inventory::ReadSuccess).snapshot
      {
        "schema_version": 1,
        "aliases": [{"legacy_id":"fixture-source","target_id":"inventory-key","provenance":"reviewed fixture"}],
        "rows": [{"id":"inventory-key","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}}]
      }
      JSON
    report = Porting::Reconciliation.reconcile(source, target, rules, inventory)
    raise "Reconciliation failed" unless report.status.analyzed? && report.mappings.first.target_id == "fixture-target"
    raise "Surface comparison failed" unless report.surfaces.first.status == "surface_match" && report.surfaces.first.source_arity == 0
    joined = report.divergences.try(&.first) || raise "Inventory join failed"
    raise "Reviewed alias failed" unless joined.entity_id == "fixture-source" && joined.divergence == "falsely_missing"
    raise "Target path lost" unless joined.target_file == "demo.cr"
  end
end

ConsumerReconciliation.verify(roundtrip)

module ConsumerVerification
  include Porting::Verification

  def self.verify : Nil
    selections = [Selection.new("example", Granularity::Case)]
    invocation = Invocation.new("fixture", "/tool", "/workspace", ["--selected", "example"],
      {} of String => String, selections, 10.seconds, 1024)
    report = %({"version":1,"tests":[{"id":"example","collected":1,"executed":1,"passed":1,"skipped":0}]})
    execution = Execution.new(ProcessStatus::Exited, stdout: Capture.new(report), exit_code: 0)
    result = CheckResult.from_json(CheckResult.new(invocation, execution).to_json)
    raise "Portable execution report lost the selected result" unless result.status.passed? && result.collection.first.executed == 1
    raise "Portable execution report lost command provenance" unless result.consistent? && result.invocation.argv == ["--selected", "example"]
    no_collection = CheckResult.new(invocation, Execution.new(ProcessStatus::Exited, exit_code: 0))
    raise "Portable execution accepted missing collection" unless no_collection.status.collection_unknown?
  end
end

ConsumerVerification.verify

policy = Porting::Completion::Policy.new("fixture", "1", source_paths: ["source"], targets: [] of Porting::Completion::Link,
  requirements: [] of Porting::Completion::Requirement)
completion = Porting::Completion::Request.new("fixture", "a" * 64, revision, operation, policy.sha256, "b" * 64)
completion_change = completion.changeset(change.before_json, revision)
unless JSON.parse(completion_change.after_json)["decision"]["recorded_status"].as_s == "ported"
  raise "Portable completion changeset lost recorded status"
end
finding = Porting::Completion::Finding.new(Porting::Completion::Criterion::Verification, Porting::Completion::Status::Missing, "No evidence")
assessment = Porting::Completion::Assessment.new("fixture", revision, policy.sha256, nil, [finding])
raise "Portable assessment accepted missing evidence" if Porting::Completion::Assessment.from_json(assessment.to_json).ready?

module ConsumerRefresh
  def self.manifest(revision : String, id : String) : Porting::BaselineRefresh::Manifest
    content = {
      schema_version: 1,
      baseline: {source_revision: revision, source_manifest_sha256: Digest::SHA256.hexdigest(revision),
                 parser_mode: "regex", parser_version: "1", tool: "fixture", tool_version: "1"},
      scope: {include_paths: ["."], exclude_patterns: [] of String}, kinds: ["method"],
      rows: [{id: id, subject: {kind: "method", name: "example"}, decision: {recorded_status: "missing"}}],
    }.to_json
    Porting::BaselineRefresh::Manifest.decode(content, expected_sha256: Digest::SHA256.hexdigest(content)).value!
  end

  def self.verify : Nil
    refresh = Porting::BaselineRefresh::Request.new(manifest("old", "before"), manifest("new", "after"))
    proposal = refresh.proposal
    raise "Portable refresh lost exact effects" unless proposal.retirements == ["before"] && proposal.additions == ["after"]
    review = Porting::Migration::Review.new(refresh, proposal.sha256, reviewer: "consumer", basis: "Reviewed fixture",
      mappings: [Porting::Migration::Mapping.new("before", "after")])
    request = Porting::Migration::Request.new("before", "after", review,
      Porting::Revision.new("consumer-project", 1_i64), Porting::OperationID.new("migration"))
    raise "Portable migration lost its reviewed binding" unless request.review.proposal.sha256 == proposal.sha256 && request.sha256.size == 64
  end
end

ConsumerRefresh.verify
puts "Standalone Porting consumer passed"

module ConsumerPlanning
  include Porting::Planning

  def self.verify : Nil
    raw = %({"schema_version":1,"baseline":{"source_revision":"work"},"rows":[{"id":"work","subject":{"kind":"class"},"decision":{"recorded_status":"ported"}}]})
    inventory = Porting::Inventory::JSONDocument.decode(raw, "console").as(Porting::Inventory::ReadSuccess).snapshot
    project = Porting::ProjectSnapshot.new(Porting::Revision.new("fixture-project", 0_i64), inventory, raw)
    mapping = Porting::Reconciliation::Mapping.new("work", "Work", "class", "work", "target", "Work", "class", "matched")
    report = Porting::Reconciliation::Report.new(Porting::Reconciliation::ReportStatus::Analyzed, [mapping],
      [] of Porting::Surface::SurfaceReport, nil, [] of Porting::Reconciliation::Diagnostic)
    inputs = Inputs.new(project, scope: ["work"], dependencies: [] of Dependency, reconciliation: report,
      assessments: [] of Porting::Completion::Assessment, policies: {} of String => String)
    result = Porting::Planning.plan(inputs).receive
    raise "Planning failed to bind exact inputs" unless result.fresh?(inputs)
    raise "Planning promoted a structural match without assessment" unless result.ready.empty?
    unit = result.blocked.first
    raise "Planning lost blocked work identity" unless unit.id == "work" && unit.diagnostics.any?(&.code.missing_assessment?)
    decoded = Proposal.from_json(result.to_json)
    raise "Planning lost its fingerprint in JSON" unless decoded.fresh?(inputs)
  end
end

ConsumerPlanning.verify
