require "spec"
require "../testdata/porting/migration_fixture"

private alias Refresh = Porting::BaselineRefresh

describe Refresh::Manifest do
  it "pins exact manifest bytes and protects the validated collections" do
    request = MigrationFixture.request
    manifest = request.old_manifest
    manifest.sha256.should eq(Digest::SHA256.hexdigest(manifest.content))
    manifest.content.should eq(MigrationFixture.json("old", MigrationFixture::OLD_ROWS))
    manifest.source_manifest_sha256.should eq(Digest::SHA256.hexdigest("old"))
    manifest.kinds.clear
    manifest.include_paths.clear
    manifest.kinds.should eq(["method"])
    manifest.include_paths.should eq(["src"])
    Refresh::Manifest.decode(manifest.content + "\n", expected_sha256: manifest.sha256).failure?.try(&.code).should eq(Porting::FailureCode::InvalidBaseline)
  end

  it "reports invalid schema, duplicate IDs and unknown parser, scope and kind declarations" do
    normal = MigrationFixture.json("old", MigrationFixture::OLD_ROWS)
    cases = {
      normal.sub(%q("schema_version":1), %q("schema_version":2))                    => "schema",
      normal.sub(%q("id":"moved"), %q("id":"exact"))                                => "Duplicate source ID",
      normal.sub(%q("parser_mode":"regex"), %q("parser_mode":"auto"))               => "parser_mode",
      normal.sub(%q("tool_version":"1"), %q("tool_version":""))                     => "tool_version",
      normal.sub(%q("include_paths":["src"]), %q("include_paths":["../src"]))       => "include_paths",
      normal.sub(%q("exclude_patterns":["vendor/**"]), %q("exclude_patterns":null)) => "exclude_patterns",
      normal.sub(%q("kinds":["method"]), %q("kinds":["function"]))                  => "outside the declared kinds",
    }
    cases.each do |content, message|
      failure = MigrationFixture.decode(content).failure? || raise "Invalid manifest was accepted"
      failure.code.should eq(Porting::FailureCode::InvalidBaseline)
      failure.message.should contain(message)
    end
  end
end

describe Refresh::Request do
  it "reports exact survivors, additions, missing IDs and ambiguous review candidates deterministically" do
    request = MigrationFixture.request
    proposal = request.proposal
    proposal.survivors.should eq(["exact"])
    proposal.additions.should eq(%w[destination extra-1 extra-2])
    proposal.retirements.should eq(%w[moved removed])
    proposal.correspondences.map { |candidate| {candidate.old_id, candidate.new_id, candidate.ambiguous?} }.should eq(
      [{"moved", "destination", false}, {"removed", "extra-1", true}, {"removed", "extra-2", true}])
    proposal.additions.clear
    proposal.to_json.should eq(MigrationFixture.request.proposal.to_json)
    proposal.sha256.should eq(MigrationFixture.request.proposal.sha256)
    request.new_manifest.content.should eq(MigrationFixture.json("new", MigrationFixture::NEW_ROWS))
  end

  it "exposes parser, producer, scope and kind changes and blocks an incompatible exact ID" do
    prior = MigrationFixture.request.old_manifest
    changed = MigrationFixture.json("next", %([{"id":"exact","subject":{"kind":"function"},"decision":{"recorded_status":"missing"}}]),
      parser: "tree-sitter", parser_version: "9", tool: "another-tool", tool_version: "3", kinds: %(["function"]),
      scope: %({"include_paths":["lib"],"exclude_patterns":[]}))
    report = Refresh::Request.new(prior, MigrationFixture.decode(changed).value!).proposal
    report.metadata_changes.should eq([Refresh::MetadataChange::ParserMode, Refresh::MetadataChange::ParserVersion,
                                       Refresh::MetadataChange::Tool, Refresh::MetadataChange::ToolVersion,
                                       Refresh::MetadataChange::Scope, Refresh::MetadataChange::Kinds])
    report.identity_conflicts.should eq(["exact"])
    report.survivors.should be_empty
    report.migration_needed?.should be_true
  end

  it "flags an addition or retirement even when no names suggest a correspondence" do
    old = MigrationFixture.request.old_manifest
    changed = MigrationFixture::OLD_ROWS.sub(%q("id":"moved"), %q("id":"fresh")).sub(%q("name":"renamed"), %q("name":"unrelated"))
    successor = MigrationFixture.decode(MigrationFixture.json("unknown names", changed)).value!
    report = Refresh::Request.new(old, successor).proposal
    report.additions.should eq(["fresh"])
    report.retirements.should eq(["moved"])
    report.correspondences.should be_empty
    report.migration_needed?.should be_true
  end

  it "only suggests pairs with the same declared kind and name" do
    kinds = %(["method","class"])
    old_rows = %([{"id":"old-method","subject":{"kind":"method","name":"read"},"decision":{"recorded_status":"missing"}}])
    new_rows = <<-JSON
      [{"id":"new-class","subject":{"kind":"class","name":"read"},"decision":{"recorded_status":"missing"}},
       {"id":"new-method","subject":{"kind":"method","name":"read"},"decision":{"recorded_status":"missing"}}]
      JSON
    previous = MigrationFixture.decode(MigrationFixture.json("old", old_rows, kinds: kinds)).value!
    successor = MigrationFixture.decode(MigrationFixture.json("new", new_rows, kinds: kinds)).value!
    candidates = Refresh::Request.new(previous, successor).proposal.correspondences
    candidates.map { |candidate| {candidate.old_id, candidate.new_id, candidate.ambiguous?} }.should eq(
      [{"old-method", "new-method", false}])
  end

  it "leaves unnamed declarations out of suggestions even when their IDs resemble legacy keys" do
    old_rows = <<-JSON
      [{"id":"src/old.ts::method::read","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}},
       {"id":"opaque-one","subject":{"kind":"method","name":" "},"decision":{"recorded_status":"missing"}}]
      JSON
    new_rows = <<-JSON
      [{"id":"src/new.ts::method::read","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}},
       {"id":"opaque-two","subject":{"kind":"method","name":"read"},"decision":{"recorded_status":"missing"}},
       {"id":"opaque-three","subject":{"kind":"method","name":" "},"decision":{"recorded_status":"missing"}}]
      JSON
    previous = MigrationFixture.decode(MigrationFixture.json("old", old_rows)).value!
    successor = MigrationFixture.decode(MigrationFixture.json("new", new_rows)).value!
    Refresh::Request.new(previous, successor).proposal.correspondences.should be_empty
  end
end
