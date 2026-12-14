require "spec"
require "../../src/porting/identity"
require "../../src/porting/discovery"

describe Porting::DeclarationIdentity do
  it "retains the v1 declaration digest on normalized and escaped inputs" do
    id = Porting::DeclarationIdentityInput.new(
      " ruby \n", " class ", " Foo::Δ\"\\name\nmore  ", " Ω ",
      [" Outer ", "::Inner\nChild"], "  (value:\u00A0String,\n   count: Int32) ", " part-β ",
    )
    Porting::DeclarationIdentity.declaration_id(id).should eq("decl:v1:3587973a37ba0fb4c1e8f0b104f96848f04631b08f3bffb11e323463e5035fc7")
  end

  it "keeps absent and present-empty identity components distinct" do
    absent = Porting::DeclarationIdentityInput.new("java", "class", "Thing")
    empty = Porting::DeclarationIdentityInput.new("java", "class", "Thing", "", [] of String, " ", "")
    Porting::DeclarationIdentity.declaration_id(absent).should eq("decl:v1:9631177c39526cc018f1f8b20b5f3f54ade15a3a6ea46e55c95492d45d2542be")
    Porting::DeclarationIdentity.declaration_id(empty).should eq("decl:v1:b429501c40053a5c3b596b725e3e3dbad77e9cce71e35e56b321f257bcfd8287")
  end

  it "retains the v1 occurrence digest and path interpretation" do
    span = Porting::Span.new(13, 27, 2, 4, 4, 9)
    paths = {
      "./src/日本語\\other.cr"   => "3b71d0963b068efc29d62ed4a57fd47ba0a96f1fb55ec0d4a1a67e12cfeb8830",
      "src/日本語/other.cr"      => "3b71d0963b068efc29d62ed4a57fd47ba0a96f1fb55ec0d4a1a67e12cfeb8830",
      "././src//日本語/other.cr" => "38bb06a9063f620bca0fc9869e13a9cd8146e87fd42cf0913a06e81942612a37",
      "C:\\src\\other.cr"     => "9f642e94caa8dc8ec10b0a1286f8fbafbfe9230b8c200167304d976d9c2b5fcf",
      ""                      => "600fc130f02ec2d5b4c6f5befd77c8bebb3ac05df16a50e92e08f816b3f4c37e",
    }
    paths.each do |path, digest|
      input = Porting::OccurrenceIdentityInput.new(path, span, " method_declaration  \n")
      Porting::DeclarationIdentity.occurrence_id(input).should eq("occ:v1:#{digest}")
    end
    expect_raises(ArgumentError, "occurrence path must be relative") do
      Porting::DeclarationIdentity.occurrence_id(Porting::OccurrenceIdentityInput.new("/src/file.cr", span, "test"))
    end
    expect_raises(ArgumentError, "occurrence path cannot traverse parents") do
      Porting::DeclarationIdentity.occurrence_id(Porting::OccurrenceIdentityInput.new("./src\\..\\other.cr", span, "test"))
    end
  end
end

describe Porting::Span do
  it "uses one span type for identities and discovery with the same JSON shape" do
    span = Porting::Discovery::Span.new(13, 27, 2, 4, 4, 9)
    expected = %({"start_byte":13,"end_byte":27,"start_line":2,"start_column":4,"end_line":4,"end_column":9})
    span.to_json.should eq(expected)
    Porting::Span.from_json(expected).should eq(span)
    span.bytes.should eq(13...27)
    span.copy_with(end_byte: 32).bytes.should eq(13...32)
    Porting::Span.line_range(2, 4).should eq(Porting::Span.new(0, 0, 2, 0, 4, 0))
  end
end

describe Porting::PortConceptIdentity do
  it "keeps the v1 digest of a reviewed cross-language concept" do
    source = Porting::PortConceptIdentityInput.new("method", "ReviewedSourceName")
    target = Porting::PortConceptIdentityInput.new("method", "ReviewedTargetName")
    Porting::PortConceptIdentity.concept_id("java", source, "crystal", target)
      .should eq("port:v1:14a99c29101b55abbb629be9d811b8fcc982a11ae7d2efdb5a6b4ca8528558ed")
  end
end

describe Porting::Identity::LegacyID do
  it "keeps exact external strings and supports the historic display projections" do
    reference = Porting::Identity::LegacyID.from_parts("lib/例.rb", "class", "::Outer::Inner")
    reference.value.should eq("lib/例.rb::class::::Outer::Inner")
    reference.legacy_parts?.should eq({"lib/例.rb", "class", "::Outer::Inner"})
    reference.legacy_name.should eq("Inner")
    Porting::Identity::LegacyID.new("opaque-legacy-key").legacy_parts?.should be_nil
    Porting::Identity::LegacyID.new("opaque-legacy-key").legacy_name.should eq("opaque-legacy-key")
  end

  it "projects known components without interpreting separators inside them" do
    reference = Porting::Identity::LegacyID.from_parts("lib/paths::with::colons.rb", "method", "Outer::Inner#go")
    reference.value.should eq("lib/paths::with::colons.rb::method::Outer::Inner#go")
  end
end

describe Porting::Identity::SourceScope do
  it "shares the legacy scoped path rules with and without a checkout root" do
    source = %q(/checkout/vendor//ruby/lib\names.rb::class::Outer::Inner)
    completion = Porting::Identity::SourceScope.new(vendor_src: " vendor/ruby/ ", expanded_root: "/checkout")
    planning = Porting::Identity::SourceScope.new(vendor_src: " vendor/ruby/ ")
    completion.canonical_id(source).should eq("lib/names.rb::class::Outer::Inner")
    planning.canonical_id(source).should eq("/checkout/vendor/ruby/lib/names.rb::class::Outer::Inner")
    planning.canonical_id(source.lchop("/checkout/")).should eq("lib/names.rb::class::Outer::Inner")
    completion.canonical_id("opaque").should eq("opaque")
    completion.canonical_id("/checkout/vendor/ruby-old/keep.rb::class::Keep").should eq("vendor/ruby-old/keep.rb::class::Keep")
    completion.canonical_file("./vendor/ruby/").should eq("vendor/ruby")
    completion.canonical_file("./vendor/ruby/lib/paths::with::colons.rb").should eq("lib/paths::with::colons.rb")
    Porting::Identity::SourceScope.new(vendor_src: " ", expanded_root: "/checkout")
      .canonical_file("/checkout/src.rb").should eq("/checkout/src.rb")
  end
end

describe Porting::Identity::LegacyID do
  it "normalizes generic parameters in legacy names" do
    legacy = Porting::Identity::LegacyID.new("logos-codegen/src/generator/mod.rs::method::Generator<'a>.impl_fast_loop")
    legacy.legacy_name.should eq("Generator<'a>.impl_fast_loop")
    legacy.normalized_name.should eq("Generator.impl_fast_loop")
    legacy.normalized_parts?.should eq({"logos-codegen/src/generator/mod.rs", "method", "Generator.impl_fast_loop"})

    Porting::Identity::LegacyID.normalize_name("Generator<'_>.generate_callback").should eq("Generator.generate_callback")
    Porting::Identity::LegacyID.normalize_name("Map<K, Vec<V>>.get").should eq("Map.get")
    Porting::Identity::LegacyID.normalize_name("plain_name").should eq("plain_name")
    Porting::Identity::LegacyID.new("no-separators").normalized_parts?.should be_nil
  end
end

describe Porting::Identity::AliasMap do
  it "resolves only an exact reviewed chain and copies its inputs" do
    first = Porting::Identity::ReviewedAlias.new("lib/old::path.rb::class::Old::Name", "renamed", "review-17")
    second = Porting::Identity::ReviewedAlias.new("renamed", "lib/new.rb::class::New::Name", "review-42")
    aliases = [first, second]
    registry = Porting::Identity::AliasMap.new(aliases)
    aliases.clear
    registry.aliases.clear
    registry.aliases.should eq([first, second])
    registry.resolve?(first.legacy_id).should eq(second.target_id)
    registry.resolve?(second.legacy_id).should eq(second.target_id)
    registry.resolve?(first.legacy_id.upcase).should be_nil
    registry.resolve?("Name").should be_nil
    registry.resolve?(second.target_id).should be_nil
  end

  it "rejects duplicated or conflicting aliases" do
    first = Porting::Identity::ReviewedAlias.new("old", "new", "review-1")
    second = Porting::Identity::ReviewedAlias.new("old", "other", "review-2")
    duplicate = expect_raises(Porting::Identity::AliasMap::Invalid) { Porting::Identity::AliasMap.new([first, first]) }
    duplicate.reason.duplicate_alias?.should be_true
    conflict = expect_raises(Porting::Identity::AliasMap::Invalid) { Porting::Identity::AliasMap.new([first, second]) }
    conflict.reason.conflicting_alias?.should be_true
    conflict.legacy_id.should eq("old")
  end

  it "rejects cycles without an implicit fallback and requires review provenance" do
    first = Porting::Identity::ReviewedAlias.new("old", "new", "review-1")
    second = Porting::Identity::ReviewedAlias.new("new", "old", "review-2")
    cycle = expect_raises(Porting::Identity::AliasMap::Invalid) { Porting::Identity::AliasMap.new([first, second]) }
    cycle.reason.cycle?.should be_true
    self_alias = Porting::Identity::ReviewedAlias.new("old", "old", "review-3")
    self_cycle = expect_raises(Porting::Identity::AliasMap::Invalid) { Porting::Identity::AliasMap.new([self_alias]) }
    self_cycle.reason.cycle?.should be_true
    unreviewed = Porting::Identity::ReviewedAlias.new("old", "new", " ")
    invalid = expect_raises(Porting::Identity::AliasMap::Invalid) { Porting::Identity::AliasMap.new([unreviewed]) }
    invalid.reason.blank_provenance?.should be_true
  end
end
