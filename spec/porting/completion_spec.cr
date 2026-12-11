require "spec"
require "../../src/porting"

private alias CompletionCore = Porting::Completion
private alias CompletionVerification = Porting::Verification
private alias CompletionInventory = Porting::Inventory

private def completion_input_contract : CompletionVerification::Profile
  inputs = [
    CompletionVerification::Input.new(CompletionVerification::Root::Source, CompletionVerification::InputRole::Source, "source"),
    CompletionVerification::Input.new(CompletionVerification::Root::Target, CompletionVerification::InputRole::Target, "target"),
    CompletionVerification::Input.new(CompletionVerification::Root::Target, CompletionVerification::InputRole::Test, "test"),
  ]
  checks = [CompletionVerification::Check.new("check", CompletionVerification::Tool.new("/tool", "version"),
    [] of CompletionVerification::Argument, [CompletionVerification::Selection.new("test", CompletionVerification::Granularity::Case)])]
  CompletionVerification::Profile.new("fixture", "1", "/source", "/target", inputs, checks)
end

describe CompletionCore::Policy do
  it "copies policy collections and fingerprints versions and precise selections" do
    source = ["source"]
    reference = CompletionInventory::Reference.new("implementation", "target", "path")
    targets = [CompletionCore::Link.new(reference, "target")]
    selection = CompletionVerification::Selection.new("test", CompletionVerification::Granularity::Case)
    requirements = [CompletionCore::Requirement.new(CompletionCore::Criterion::ReviewedMapping, "check", selection)]
    policy = CompletionCore::Policy.new("exact", "1", source_paths: source, targets: targets, requirements: requirements)
    before = policy.sha256
    policy.to_json.should contain(%("digest_version":1))
    source.clear
    targets.clear
    requirements.clear
    policy.source_paths.clear
    policy.targets.clear
    policy.requirements.clear
    policy.source_paths.should eq(["source"])
    policy.targets.first.reference.should eq(reference)
    policy.requirements.first.selection.should eq(selection)
    policy.sha256.should eq(before)
    Digest::SHA256.hexdigest(policy.to_json).should eq(before)
    changed_version = CompletionCore::Policy.new("exact", "2", source_paths: policy.source_paths, targets: policy.targets, requirements: policy.requirements)
    changed_version.sha256.should_not eq(before)
    wide = CompletionCore::Requirement.new(CompletionCore::Criterion::ReviewedMapping, "check",
      CompletionVerification::Selection.new("test", CompletionVerification::Granularity::Suite))
    changed_selection = CompletionCore::Policy.new("exact", "1", source_paths: policy.source_paths, targets: policy.targets, requirements: [wide])
    changed_selection.sha256.should_not eq(before)
  end

  it "reports non-vacuous pure assessment of an empty scope and never infers evidence from ported" do
    seed = %({"schema_version":1,"rows":[{"id":"exact","subject":{"kind":"method"},"decision":{"recorded_status":"ported"}}]})
    inventory = CompletionInventory::JSONDocument.decode(seed, "fixture.json").as(CompletionInventory::ReadSuccess).snapshot
    revision = Porting::Revision.new("project", 2)
    snapshot = Porting::ProjectSnapshot.new(revision, inventory, seed)
    policy = CompletionCore::Policy.new("exact", "1", source_paths: [] of String, targets: [] of CompletionCore::Link,
      requirements: [] of CompletionCore::Requirement)
    missing = CompletionCore::Finding.new(CompletionCore::Criterion::Verification, CompletionCore::Status::Missing, "No authoritative receipt")
    assessed = policy.evaluate("exact", snapshot, completion_input_contract, nil, nil, missing)
    assessed.ready?.should be_false
    assessed.revision.should eq(revision)
    assessed.findings.select(&.status.no_evidence?).map(&.criterion).should eq([
      CompletionCore::Criterion::Source,
      CompletionCore::Criterion::Target,
      CompletionCore::Criterion::ReviewedMapping,
      CompletionCore::Criterion::ExecutedTest,
    ])
    assessed.findings.select(&.status.missing?).map(&.criterion).should eq([CompletionCore::Criterion::Baseline, CompletionCore::Criterion::Verification])
    assessed.findings.clear
    CompletionCore::Assessment.from_json(assessed.to_json).findings.size.should eq(8)
  end

  it "rejects unsupported criterion kinds, invalid granularity, bad paths and unbound execution requirements" do
    test = CompletionVerification::Selection.new("test", CompletionVerification::Granularity::Case)
    invalid = CompletionVerification::Selection.new("test", CompletionVerification::Granularity.new(123))
    [
      CompletionCore::Requirement.new(CompletionCore::Criterion.new(123), "check", test),
      CompletionCore::Requirement.new(CompletionCore::Criterion::ExecutedTest, "check", test),
      CompletionCore::Requirement.new(CompletionCore::Criterion::Surface, "check", invalid),
    ].each do |requirement|
      error = expect_raises(Porting::ProjectError) do
        CompletionCore::Policy.new("exact", "1", source_paths: ["source"], targets: [] of CompletionCore::Link, requirements: [requirement])
      end
      error.failure.code.should eq(Porting::FailureCode::InvalidCompletion)
    end
    [".", "../escape", "/absolute", "ends/", "sub//path", "sub\\path"].each do |path|
      error = expect_raises(Porting::ProjectError) do
        CompletionCore::Policy.new("exact", "1", source_paths: [path], targets: [] of CompletionCore::Link,
          requirements: [] of CompletionCore::Requirement)
      end
      error.failure.code.should eq(Porting::FailureCode::InvalidCompletion)
    end
    mismatched_reference = CompletionCore::Link.new(CompletionInventory::Reference.new("implementation", "original", "path"), "other")
    expect_raises(Porting::ProjectError, "identify its captured file exactly") do
      CompletionCore::Policy.new("exact", "1", source_paths: ["source"], targets: [mismatched_reference], requirements: [] of CompletionCore::Requirement)
    end
  end
end

describe CompletionCore::Request do
  it "validates exact IDs, digests, expected revisions, operation IDs and raw changesets" do
    revision = Porting::Revision.new("project", 7)
    token = Porting::OperationID.new("complete")
    sha = "a" * 64
    row = %({"id":"exact","decision":{"recorded_status":"partial","detail":1.00000000000000001}})
    request = CompletionCore::Request.new("exact", sha, revision, token, sha, sha)
    changeset = request.changeset(row, revision)
    changeset.after_revision.number.should eq(8)
    changeset.after_json.should contain("1.00000000000000001")
    changeset.after_json.should contain(%("recorded_status":"ported"))
    expect_raises(Porting::ProjectError) { request.changeset(row, Porting::Revision.new("other-project", 7)) }.failure.code.should eq(Porting::FailureCode::RevisionConflict)
    expect_raises(Porting::ProjectError) { request.changeset(row.sub("exact", "Exact"), revision) }.failure.code.should eq(Porting::FailureCode::MissingID)
    expect_raises(Porting::ProjectError) { CompletionCore::Request.new("exact", "a", revision, token, sha, sha) }.failure.code.should eq(Porting::FailureCode::InvalidCompletion)
    expect_raises(Porting::ProjectError) { CompletionCore::Request.new("exact", sha, revision, token, sha, "invalid") }.failure.code.should eq(Porting::FailureCode::InvalidCompletion)
    expect_raises(Porting::ProjectError) { CompletionCore::Request.new("exact\0", sha, revision, token, sha, sha) }.failure.code.should eq(Porting::FailureCode::InvalidID)
    expect_raises(Porting::ProjectError) { CompletionCore::Request.new("exact", sha, Porting::Revision.new("project", -1), token, sha, sha) }.failure.code.should eq(Porting::FailureCode::InvalidRevision)
    expect_raises(Porting::ProjectError) { CompletionCore::Request.new("exact", sha, revision, Porting::OperationID.new(""), sha, sha) }.failure.code.should eq(Porting::FailureCode::InvalidOperationID)
    last = Porting::Revision.new("project", Int64::MAX)
    saturated = CompletionCore::Request.new("exact", sha, last, token, sha, sha)
    expect_raises(Porting::ProjectError) { saturated.changeset(row, last) }.failure.code.should eq(Porting::FailureCode::InvalidRevision)
  end
end
