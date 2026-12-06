require "spec"
require "file/tempfile"
require "../../src/porting"

private alias Inventory = Porting::Inventory

describe Porting::Inventory::LegacyTSV do
  it "preserves the historical positional, whitespace and duplicate behavior" do
    input = [
      "   # ignored comment",
      "\t ",
      " a::method::name \t method \t status \t \t first ",
      "b\tkind\tstatus\t file \t second \t sixth ",
      "b\tkind\tstatus\t file \t third \t tests \t seventh ",
      "d\tkind\tstatus\t file \t fourth \t tests \t eighth \t ignored ",
    ].join("\r\n")

    rows = Inventory::LegacyTSV.read_legacy(IO::Memory.new(input), "legacy.tsv")
    rows.map(&.source_id).should eq([" a::method::name ", "b", "b", "d"])
    rows.first.kind.should eq(" method ")
    rows.first.status.should eq(" status ")
    rows.map(&.crystal_refs).should eq(%w[- file file file])
    rows.map(&.target_symbol).should eq(["", "second", "third", "fourth"])
    rows.map(&.test_refs).should eq(["", "", "tests", "tests"])
    rows.map(&.notes).should eq(%w[first second third eighth])
    rows.first.source_file.should eq(" a")
    rows.first.source_name.should eq("name ")
    Inventory::LegacyTSV.read_legacy(IO::Memory.new("\r\n # empty\r\n"), "empty.tsv").should be_empty
    expect_raises(Exception, "Malformed row in legacy.tsv: bad\trow") do
      Inventory::LegacyTSV.read_legacy(IO::Memory.new("bad\trow\r\n"), "legacy.tsv")
    end
  end

  it "reads declared columns and preserves exact legacy bytes through JSON" do
    input = " # hidden comment\r\n# source_id\tkind\tstatus\tcrystal_refs\ttarget_symbol\ttest_refs\tnotes\textra\r\n" +
            "# kinds=method,class\r\n\r\n b::method::other \tmethod\tcustom:reviewed\t-\tother\t\t note \t unknown \textra \r\n" +
            "A::class::Foo\tclass\tported\tfile\tFoo\t-\tother note\t"

    source = Inventory::LegacyTSV.decode(input, "portable.tsv").as(Inventory::ReadSuccess).snapshot
    source.schema.declared_kinds.should eq(%w[method class])
    source.schema.scope.should be_nil
    source.rows.map(&.id).should eq([" b::method::other ", "A::class::Foo"])
    row = source.rows.first
    row.decision.recorded_status.should eq("custom:reviewed")
    row.decision.notes.should eq(" note ")
    row.references.should eq([
      Inventory::Reference.new("implementation", "-", "legacy-tsv-cell"),
      Inventory::Reference.new("target_symbol", "other", "legacy-tsv-cell"),
      Inventory::Reference.new("test", "", "legacy-tsv-cell"),
    ])
    row.legacy_columns.should eq([" b::method::other ", "method", "custom:reviewed", "-", "other", "", " note ", " unknown ", "extra "])
    source.legacy_header.should eq(%w[source_id kind status crystal_refs target_symbol test_refs notes extra])
    source.row?("b::method::other").should be_nil
    source.provenance.format.should eq(Inventory::Format::LegacyTSV)
    source.provenance.source.should eq("portable.tsv")
    source.provenance.sha256.should eq(Digest::SHA256.hexdigest(input))
    relocated = Inventory::LegacyTSV.decode(input, "elsewhere.tsv").as(Inventory::ReadSuccess).snapshot
    relocated.provenance.sha256.should eq(source.provenance.sha256)
    relocated.provenance.source.should eq("elsewhere.tsv")

    json = Inventory::JSONDocument.export(source)
    loaded = Inventory::JSONDocument.decode(json, "portable.json").as(Inventory::ReadSuccess).snapshot
    loaded.schema.declared_kinds.should eq(source.schema.declared_kinds)
    loaded.rows.map(&.fields).should eq(source.rows.map(&.fields))
    loaded.rows.first.legacy_columns.should eq(row.legacy_columns)
    loaded.legacy_header.try(&.clear)
    loaded.legacy_header.should eq(source.legacy_header)
    Inventory::LegacyTSV.export(loaded).should eq(input)
    Inventory::JSONDocument.export(loaded).should eq(json)

    edited = json.sub("custom:reviewed", "custom:other")
    result = Inventory::JSONDocument.decode(edited, "edited.json").as(Inventory::ReadFailure)
    result.diagnostic.code.should eq(Inventory::DiagnosticCode::ArchiveMismatch)
    bad_archive = json.sub(source.provenance.sha256, "000")
    Inventory::JSONDocument.decode(bad_archive, "bad.json").as(Inventory::ReadFailure).diagnostic.code.should eq(Inventory::DiagnosticCode::ArchiveMismatch)
  end

  it "detects duplicate exact keys and reports both physical line numbers" do
    content = "# header\r\nid\tclass\tmissing\t-\tfirst\r\n\r\nid\tclass\tported\tref\tsecond"
    result = Inventory::LegacyTSV.decode(content, "duplicate.tsv").as(Inventory::ReadFailure)
    result.diagnostic.code.should eq(Inventory::DiagnosticCode::DuplicateSourceID)
    result.diagnostic.position.should eq(4)
    result.diagnostic.previous_position.should eq(2)
  end

  it "rejects late or repeated schema declarations and invalid UTF-8" do
    row = "id\tclass\tmissing\t-\tnote"
    inputs = [
      "#{row}\n# source_id\tkind\tstatus\tcrystal_refs\tnotes",
      "#{row}\n# kinds=class",
      "# kinds=class,class\n#{row}",
      "# kinds=class\n# kinds=class\n#{row}",
      "# kinds=method\n#{row}",
      "#{row}\n" + String.new(Bytes[0xff]),
    ]
    inputs.each do |input|
      Inventory::LegacyTSV.decode(input, "invalid.tsv").as(Inventory::ReadFailure).diagnostic.code.should eq(Inventory::DiagnosticCode::MalformedInput)
    end
  end

  it "reads the authoritative inventory through both projections without rewriting it" do
    path = File.expand_path("../../plans/inventory/typescript_port_inventory.tsv", __DIR__)
    content = File.read(path)
    old_rows = File.open(path) { |file| Inventory::LegacyTSV.read_legacy(file, path) }
    snapshot = Inventory::LegacyTSV.decode(content, path).as(Inventory::ReadSuccess).snapshot
    snapshot.rows.size.should be > 0
    snapshot.rows.map(&.id).should eq(old_rows.map(&.source_id))
    snapshot.rows.map(&.decision.recorded_status).should eq(old_rows.map(&.status))
    notes_index = snapshot.legacy_header.try(&.index("notes")) || raise "Expected declared notes column"
    snapshot.rows.each do |row|
      row.decision.notes.should eq(row.legacy_columns.try(&.[notes_index]?))
    end

    portable = Inventory::JSONDocument.export(snapshot)
    imported = Inventory::JSONDocument.decode(portable, "authoritative.json").as(Inventory::ReadSuccess).snapshot
    Inventory::LegacyTSV.export(imported).should eq(content)
  end
end

describe Porting::Inventory::JSONDocument do
  it "retains nested data, explicit null and missing keys, and uses exact reviewed aliases" do
    input = <<-JSON
      {"schema_version":1,"kinds":["class","constant"],
       "baseline":{"source_revision":"e3e8aa5","parser_mode":"tree-sitter"},
       "scope":{"include_paths":["src"],"exclude_patterns":["src/generated/**"],"next":null},
       "aliases":[{"legacy_id":"Old::Thing","target_id":"src/Foo::class::Foo","provenance":"review 1"}],
       "rows":[{"id":"src/Foo::class::Foo","subject":{"kind":"class","language":"type-script"},
                "decision":{"recorded_status":"later/v8","notes":null},
                "references":[{"role":"evidence","locator":"checks/receipt-42","scheme":"verification-receipt","unknown":null}],
                "evidence":[{"cases":["one",null],"summary":{"ok":true}}]},
               {"id":"src/foo::class::Foo","subject":{"kind":"class"},"decision":{"recorded_status":"missing"}}],
       "metadata":{"unset":null,"unknown":[{"v":1.25}],"decimal":1.234567890123456789,"largest":9223372036854775807,"title":"名前"}}
      JSON

    snapshot = Inventory::JSONDocument.decode(input, "native.json").as(Inventory::ReadSuccess).snapshot
    snapshot.schema.version.should eq(1)
    snapshot.schema.baseline.should eq(Inventory::Baseline.new("e3e8aa5", parser_mode: "tree-sitter"))
    scope = snapshot.schema.scope || raise "Expected declared inventory scope"
    scope.include_paths.should eq(["src"])
    scope.exclude_patterns.should eq(["src/generated/**"])
    first = snapshot.rows.first
    first.subject.should eq(Inventory::Subject.new("class", "type-script"))
    first.decision.recorded_status.should eq("later/v8")
    first.field?("decision").try(&.["notes"]?).should eq(JSON::Any.new(nil))
    snapshot.rows.last.field?("decision").try(&.["notes"]?).should be_nil
    first.references.should eq([Inventory::Reference.new("evidence", "checks/receipt-42", "verification-receipt")])
    first.field?("evidence").should eq(JSON.parse(%([{"cases":["one",null],"summary":{"ok":true}}])))
    metadata = snapshot.document_field?("metadata") || raise "Expected document metadata"
    metadata["unknown"].should eq(JSON.parse(%([{"v":1.25}])))
    metadata["largest"].as_i64.should eq(Int64::MAX)
    metadata["title"].as_s.should eq("名前")
    snapshot.row?("Old::Thing").should be_nil
    snapshot.resolve?("Old::Thing").should eq(first)
    snapshot.resolve?("old::thing").should be_nil
    snapshot.rows.map(&.id).should eq(["src/Foo::class::Foo", "src/foo::class::Foo"])
    snapshot.select { |row| row.decision.recorded_status == "missing" }.map(&.id).should eq(["src/foo::class::Foo"])

    snapshot.rows.clear
    snapshot.aliases.clear
    first.references.clear
    snapshot.schema.declared_kinds.try(&.clear)
    scope.include_paths.try(&.clear)
    first.field?("evidence").try { |value| value[0]["cases"].as_a.clear }
    snapshot.document_field?("metadata").try { |value| value["unknown"].as_a.clear }
    snapshot.rows.size.should eq(2)
    snapshot.aliases.size.should eq(1)
    snapshot.schema.declared_kinds.should eq(%w[class constant])
    scope.include_paths.should eq(["src"])
    first.field?("evidence").should eq(JSON.parse(%([{"cases":["one",null],"summary":{"ok":true}}])))
    first.references.size.should eq(1)
    snapshot.document_field?("metadata").should eq(metadata)
    Inventory::JSONDocument.export(snapshot).should eq(input)
    Inventory::LegacyTSV.export(snapshot).should be_nil
  end

  it "fails on malformed documents, unsupported versions and duplicate keys" do
    invalid = [
      {"", Inventory::DiagnosticCode::MalformedInput},
      {" \t\n", Inventory::DiagnosticCode::MalformedInput},
      {String.new(Bytes[0xff]), Inventory::DiagnosticCode::MalformedInput},
      {"true", Inventory::DiagnosticCode::MalformedInput},
      { %({"schema_version":2,"rows":[]}), Inventory::DiagnosticCode::UnsupportedSchema },
      { %({"schema_version":1,"rows":null}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[]} []), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[],"rows":[]}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[],"metadata":{"a":1,"a":2}}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[],"metadata":{"overflow":9223372036854775808}}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[],"baseline":{"source_manifest_sha256":"a"}}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[],"kinds":["class","class"]}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[],"kinds":[" "]}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"kinds":[],"rows":[{"id":"a","subject":{"kind":"class"},"decision":{"recorded_status":"unknown"}}]}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[{"id":" ","subject":{"kind":"class"},"decision":{"recorded_status":"unknown"}}]}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[{"id":"a","subject":{"kind":""},"decision":{"recorded_status":"unknown"}}]}), Inventory::DiagnosticCode::MalformedInput },
      { %({"schema_version":1,"rows":[{"id":"a","subject":{"kind":"class"},"decision":{"recorded_status":" "}}]}), Inventory::DiagnosticCode::MalformedInput },
    ]
    invalid.each do |input, code|
      result = Inventory::JSONDocument.decode(input, "bad.json").as(Inventory::ReadFailure)
      result.diagnostic.code.should eq(code)
      result.diagnostic.source.should eq("bad.json")
    end
  end

  it "rejects duplicate row IDs, alias collisions, unresolved targets and cycles" do
    row = %({"id":"exact","subject":{"kind":"class"},"decision":{"recorded_status":"unknown"}})
    input = %({"schema_version":1,"rows":[#{row},#{row}]})
    duplicate = Inventory::JSONDocument.decode(input, "duplicate.json").as(Inventory::ReadFailure).diagnostic
    duplicate.code.should eq(Inventory::DiagnosticCode::DuplicateSourceID)
    duplicate.position.should eq(2)
    duplicate.previous_position.should eq(1)

    invalid_aliases = [
      %([{"legacy_id":"exact","target_id":"exact","provenance":"review 1"}]),
      %([{"legacy_id":"old","target_id":"absent","provenance":"review 1"}]),
      %([{"legacy_id":"old","target_id":"exact","provenance":"review 1"},{"legacy_id":"old","target_id":"exact","provenance":"review 1"}]),
      %([{"legacy_id":"old","target_id":"away","provenance":"review 1"},{"legacy_id":"away","target_id":"old","provenance":"review 1"}]),
    ]
    invalid_aliases.each do |aliases|
      input = %({"schema_version":1,"rows":[#{row}],"aliases":#{aliases}})
      Inventory::JSONDocument.decode(input, "aliases.json").as(Inventory::ReadFailure).diagnostic.code.should eq(Inventory::DiagnosticCode::InvalidAlias)
    end
    other = row.sub("exact", "other")
    shadow = %({"schema_version":1,"rows":[#{row},#{other}],"aliases":[{"legacy_id":"exact","target_id":"other","provenance":"review 1"}]})
    issue = Inventory::JSONDocument.decode(shadow, "shadow.json").as(Inventory::ReadFailure).diagnostic
    issue.code.should eq(Inventory::DiagnosticCode::InvalidAlias)
    issue.message.should contain("shadows an exact source ID")
  end

  it "exports constructed snapshots with scope, baseline, aliases and extensions" do
    raw = JSON.parse(%({"extensions":{"z":null,"a":[1]},"decision":{"recorded_status":"open","notes":null},"subject":{"kind":"class"},"id":"key"})).as_h
    row = Inventory::Row.new(raw, 1, "in-memory")
    raw["id"] = JSON::Any.new("other")
    raw["subject"].as_h["kind"] = JSON::Any.new("other-kind")
    row.id.should eq("key")
    row.subject.kind.should eq("class")
    row.field?("id").should eq(JSON::Any.new("key"))
    row.field?("subject").try(&.["kind"]).should eq(JSON::Any.new("class"))

    scope = Inventory::Scope.new(["src"], [] of String)
    baseline = Inventory::Baseline.new("source", "a" * 64, "regex")
    schema = Inventory::Schema.new(1, ["class"], scope, baseline)
    provenance = Inventory::Provenance.for_content(Inventory::Format::JSON, "in-memory", "construction context")
    aliases = [Porting::Identity::ReviewedAlias.new("old", "key", "review 1")]
    extensions = {"metadata" => JSON.parse(%({"z":null,"a":"metadata"}))}
    snapshot = Inventory::Snapshot.new([row], schema, provenance, aliases, extensions)
    Inventory::LegacyTSV.export(snapshot).should be_nil
    exported = Inventory::JSONDocument.export(snapshot)
    exported.should contain(%("extensions":{"a":[1],"z":null}))
    exported.should contain(%("metadata":{"a":"metadata","z":null}))

    loaded = Inventory::JSONDocument.decode(exported, "constructed.json").as(Inventory::ReadSuccess).snapshot
    loaded.schema.baseline.should eq(baseline)
    loaded.schema.declared_kinds.should eq(["class"])
    loaded.schema.scope.should eq(scope)
    loaded.document_field?("metadata").should eq(extensions["metadata"])
    loaded.resolve?("old").try(&.id).should eq("key")
    loaded.rows.first.fields.should eq(row.fields)
    expect_raises(Inventory::Invalid, "Reserved document extension") do
      Inventory::Snapshot.new([row], schema, provenance, extensions: {"rows" => JSON::Any.new(nil)})
    end
  end

  it "rejects constructed values that cannot round-trip through JSON" do
    fields = JSON.parse(%({"id":"key","subject":{"kind":"class"},"decision":{"recorded_status":"open"}})).as_h
    schema = Inventory::Schema.new
    provenance = Inventory::Provenance.for_content(Inventory::Format::JSON, "in-memory", "constructed JSON")
    invalid_text = String.new(Bytes[0xff])
    invalid_values = [invalid_text, Float64::NAN, Float64::INFINITY, -Float64::INFINITY].map { |raw| JSON::Any.new(raw) }
    row = Inventory::Row.new(fields, 1, provenance.source)
    invalid_snapshots = invalid_values.flat_map do |value|
      payload = JSON::Any.new({"nested" => JSON::Any.new([value])})
      extensions = {"metadata" => payload}
      invalid_row = Inventory::Row.new(fields.merge(extensions), 1, provenance.source)
      [Inventory::Snapshot.new([invalid_row], schema, provenance),
       Inventory::Snapshot.new([row], schema, provenance, extensions: extensions)]
    end
    invalid_snapshots.concat([
      Inventory::Snapshot.new([row], schema, provenance, extensions: {invalid_text => JSON::Any.new(nil)}),
      Inventory::Snapshot.new([row], Inventory::Schema.new(scope: Inventory::Scope.new([invalid_text])), provenance),
      Inventory::Snapshot.new([row], schema, provenance, [Porting::Identity::ReviewedAlias.new("old", "key", invalid_text)]),
    ])
    invalid_snapshots.each do |snapshot|
      error = expect_raises(Inventory::Invalid) { Inventory::JSONDocument.export(snapshot) }
      error.diagnostic.code.should eq(Inventory::DiagnosticCode::MalformedInput)
      error.diagnostic.source.should eq(provenance.source)
    end

    finite = [JSON::Any.new(Float64::MAX), JSON::Any.new(Int64::MIN)]
    snapshot = Inventory::Snapshot.new([row], schema, provenance, extensions: {"boundary" => JSON::Any.new(finite)})
    exported = Inventory::JSONDocument.export(snapshot)
    imported = Inventory::JSONDocument.decode(exported, "finite.json").as(Inventory::ReadSuccess).snapshot
    imported.document_field?("boundary").try(&.as_a).should eq(finite)
  end
end

describe Porting::Inventory::FileStore do
  it "returns typed results through independent buffered read channels" do
    File.tempfile("porting-inventory", ".json") do |file|
      file.print(%({"schema_version":1,"rows":[]}))
      file.flush
      store : Inventory::LedgerStore = Inventory::FileStore.new(file.path, Inventory::Format::JSON)
      reads = Array.new(4) { store.read }
      reads.each do |channel|
        result = channel.receive.as(Inventory::ReadSuccess)
        result.snapshot.rows.should be_empty
        result.snapshot.provenance.source.should eq(file.path)
        channel.receive?.should be_nil
      end
      unknown = Inventory::FileStore.new("#{file.path}.missing", Inventory::Format::JSON).read.receive.as(Inventory::ReadFailure)
      unknown.diagnostic.code.should eq(Inventory::DiagnosticCode::ReadFailed)
    ensure
      file.delete
    end
  end
end
