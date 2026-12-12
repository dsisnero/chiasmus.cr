require "../../../src/porting"

module MigrationFixture
  alias Refresh = Porting::BaselineRefresh
  alias Migration = Porting::Migration

  OLD_ROWS = <<-JSON
    [{"id":"exact","subject":{"kind":"method","name":"original","unknown":2.3000000000000000000007},"decision":{"recorded_status":"partial","notes":"keep me","unknown":1.00000000000000000123}},
     {"id":"moved","subject":{"kind":"method","name":"renamed"},"decision":{"recorded_status":"ported","notes":"reviewed claim"},"references":[{"role":"implementation","locator":"target","scheme":"path"},{"role":"test","locator":"test.sh","scheme":"path"}]},
     {"id":"removed","subject":{"kind":"method","name":"shared"},"decision":{"recorded_status":"skipped"}}]
    JSON

  NEW_ROWS = <<-JSON
    [{"id":"extra-2","subject":{"kind":"method","name":"shared"},"decision":{"recorded_status":"ported"}},
     {"id":"exact","subject":{"kind":"method","name":"original","new_unknown":1.230000000000000000007E-42},"decision":{"recorded_status":"missing"}},
     {"id":"destination","subject":{"kind":"method","name":"renamed"},"decision":{"recorded_status":"missing"}},
     {"id":"extra-1","subject":{"kind":"method","name":"shared"},"decision":{"recorded_status":"skipped"},"references":[{"role":"test","locator":"unsupported","scheme":"path"}]}]
    JSON

  def self.json(revision : String, rows : String, *, parser : String = "regex", parser_version : String = "1",
                tool : String = "fixture-discover", tool_version : String = "1", kinds : String = %(["method"]),
                scope : String = %({"include_paths":["src"],"exclude_patterns":["vendor/**"],"unknown":-0.000e+03})) : String
    <<-JSON
    {"schema_version":1,"baseline":{"source_revision":#{revision.to_json},"source_manifest_sha256":"#{Digest::SHA256.hexdigest(revision)}","parser_mode":#{parser.to_json},"parser_version":#{parser_version.to_json},"tool":#{tool.to_json},"tool_version":#{tool_version.to_json},"unknown":7.000000000000000037},"scope":#{scope},"kinds":#{kinds},"rows":#{rows},"unknown":4.000000000000000004}
    JSON
  end

  def self.decode(content : String) : Porting::Outcome(Refresh::Manifest)
    Refresh::Manifest.decode(content, expected_sha256: Digest::SHA256.hexdigest(content))
  end

  def self.request : Refresh::Request
    Refresh::Request.new(decode(json("old", OLD_ROWS)).value!, decode(json("new", NEW_ROWS)).value!)
  end

  def self.review(request : Refresh::Request = self.request, *, reviewer : String = "maintainer",
                  proposal_sha256 : String = request.proposal.sha256,
                  mappings : Array(Migration::Mapping) = [Migration::Mapping.new("moved", "destination")]) : Migration::Review
    Migration::Review.new(request, proposal_sha256, reviewer: reviewer, basis: "Compared both source declarations and reviewed the full refresh", mappings: mappings)
  end

  def self.seed : String
    fields = Porting::RawJSON.object(json("old", OLD_ROWS))
    fields["aliases"] = <<-JSON
      [{"legacy_id":"read-moved","target_id":"moved","provenance":"legacy review","unknown":2.01234567890123456789},
       {"legacy_id":"read-removed","target_id":"removed","provenance":"legacy review"}]
      JSON
    Porting::RawJSON.write_object(fields)
  end
end
