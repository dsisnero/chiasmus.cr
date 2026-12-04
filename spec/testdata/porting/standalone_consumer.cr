require "porting"

{% for namespace in %w[Chiasmus Crig MCP] %}
  {% if @top_level.has_constant?(namespace) %}
    {% raise "Forbidden Porting dependency: #{namespace.id}" %}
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

puts "Standalone Porting consumer passed"
