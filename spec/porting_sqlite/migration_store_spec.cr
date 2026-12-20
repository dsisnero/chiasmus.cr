require "spec"
require "../testdata/porting/migration_fixture"
require "../testdata/porting/completion_fixture"

private alias M9 = Porting::Migration
private alias Fault = Porting::FailureCode

private def migration_fixture(&)
  parent = File.join(ENV["PORTING_SQLITE_TEST_TMPDIR"]? || Dir.tempdir, "porting migration % + #{Random::Secure.hex(8)}")
  Dir.mkdir(parent, 0o700)
  yield parent
ensure
  CompletionFixture.remove(parent) if parent
end

private def migration_token(value : String) : Porting::OperationID
  Porting::OperationID.new(value)
end

private def assert_no_publication(store : Porting::SQLiteStore, before : Porting::ProjectSnapshot, token : Porting::OperationID) : Nil
  current = store.read.receive.value!
  current.revision.should eq(before.revision)
  current.inventory.json_source.should eq(before.inventory.json_source)
  current.inventory.row?("destination").should be_nil
  current.inventory.resolve?("read-moved").try(&.id).should eq("moved")
  store.retired_id("moved").receive.value!.should be_nil
  store.retired_id("removed").receive.value!.should be_nil
  store.baseline_manifest.receive.value!.try(&.sha256).should eq(MigrationFixture.request.old_manifest.sha256)
  store.baseline_manifest(MigrationFixture.request.new_manifest.sha256).receive.value!.should be_nil
  store.history(token).receive.value!.should be_nil
  store.migration_history(token).receive.value!.should be_nil
  store.migration_receipt(token).receive.value!.should be_nil
end

private class MigrationProcess
  def self.build(parent : String) : String
    source = File.expand_path("../testdata/porting/migration_worker.cr", __DIR__)
    name = {% if flag?(:win32) %} "migration-worker.exe" {% else %} "migration-worker" {% end %}
    path = File.join(parent, name)
    output = IO::Memory.new
    status = Process.run("crystal", ["build", source, "-o", path], output: output, error: output)
    raise "Could not compile migration worker: #{output}" unless status.success?
    path
  end

  def initialize(binary : String, mode : String, directory : String, revision : Porting::Revision, token : Porting::OperationID)
    @process = Process.new(binary, [mode, directory, revision.project_id, revision.number.to_s, token.value],
      input: Process::Redirect::Pipe, output: Process::Redirect::Pipe, error: STDERR)
  end

  def line : String
    result = Channel(String?).new(1)
    spawn do
      result.send(@process.output.gets)
    rescue IO::Error
      result.send(nil)
    end
    select
    when value = result.receive
      value || raise "Migration worker exited before sending its checkpoint"
    when timeout(15.seconds)
      raise "Timed out waiting for migration worker checkpoint"
    end
  end

  def stop : Process::Status
    if status = @status
      return status
    end

    unless @process.terminated?
      {% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
        @process.terminate(graceful: false)
      {% elsif flag?(:win32) %}
        @process.terminate
      {% else %}
        @process.signal(Signal::KILL)
      {% end %}
    end
    @status = @process.wait
  end
end

describe Porting::SQLiteStore do
  it "requires an explicit schema upgrade, retains earlier history and rejects a mismatched binding" do
    migration_fixture do |parent|
      request = MigrationFixture.request
      directory = File.join(parent, "project")
      seed = MigrationFixture.seed
      store = Porting::SQLiteStore.seed(directory, seed).receive.value!
      initial = store.read.receive.value!
      edit = Porting::UpdatePatch.new(notes: "historical note")
      edit_id = migration_token("old edit")
      prior = store.update_id("moved", edit, expected_revision: initial.revision, operation_id: edit_id).receive.value!
      reopened = Porting::SQLiteStore.open(directory).receive.value!
      review = MigrationFixture.review(request)
      reopened.migrate_id("moved", "destination", review, expected_revision: prior.after_revision, operation_id: migration_token("migrate"))
        .receive.failure?.try(&.code).should eq(Fault::MigrationUnsupported)
      Porting::SQLiteStore.upgrade_for_refresh(directory, request.new_manifest).receive.failure?.try(&.code).should eq(Fault::BaselineMismatch)
      reopened.update_id("moved", edit, expected_revision: initial.revision, operation_id: edit_id).receive.value!.should eq(prior)
      upgraded = Porting::SQLiteStore.upgrade_for_refresh(directory, request.old_manifest).receive.value!
      upgraded.baseline_manifest.receive.value!.try(&.sha256).should eq(request.old_manifest.sha256)
      upgraded.read.receive.value!.revision.should eq(prior.after_revision)
      upgraded.read.receive.value!.seed_json.should eq(seed)
      upgraded.receipt(edit_id).receive.value!.should eq(prior)
      upgraded.migrate_id("moved", "destination", review, expected_revision: prior.after_revision, operation_id: edit_id)
        .receive.failure?.try(&.code).should eq(Fault::OperationConflict)
      Porting::SQLiteStore.upgrade_for_refresh(directory, request.old_manifest).receive.success?.should be_true
      Porting::SQLiteStore.upgrade_for_refresh(directory, request.new_manifest).receive.failure?.try(&.code).should eq(Fault::BaselineMismatch)
    end
  end

  it "requires explicit old provenance and compares unknown raw baseline inputs without rounding" do
    migration_fixture do |parent|
      manifest = MigrationFixture.request.old_manifest
      seed = MigrationFixture.seed
      incomplete = seed.sub(%q("parser_version":"1",), "")
      changed = seed.sub("7.000000000000000037", "7.000000000000000039")
      [incomplete, changed].each_with_index do |content, position|
        directory = File.join(parent, "legacy-#{position}")
        store = Porting::SQLiteStore.seed(directory, content, completion: true).receive.value!
        failure = Porting::SQLiteStore.upgrade_for_refresh(directory, manifest).receive.failure?
        failure.try(&.code).should eq(Fault::BaselineMismatch)
        failure.try(&.message).to_s.should contain("explicit baseline")
        store.read.receive.value!.seed_json.should eq(content)
        store.baseline_manifest.receive.failure?.try(&.code).should eq(Fault::MigrationUnsupported)
      end
      directory = File.join(parent, "invalid-new-store")
      Porting::SQLiteStore.seed(directory, changed, refresh_baseline: manifest).receive.failure?.try(&.code).should eq(Fault::BaselineMismatch)
      File.exists?(directory).should be_false
    end
  end

  it "publishes the reviewed baseline, raw existing claims, exact aliases and retirement history together" do
    migration_fixture do |parent|
      request = MigrationFixture.request
      review = MigrationFixture.review(request)
      directory = File.join(parent, "project")
      seed = MigrationFixture.seed
      store = Porting::SQLiteStore.seed(directory, seed, refresh_baseline: request.old_manifest).receive.value!
      before = store.read.receive.value!
      token = migration_token("publish")
      preview = store.dry_run_migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token).receive.value!
      preview.additions.should eq(%w[extra-1 extra-2])
      preview.retirements.map { |item| {item.id, item.replacement_id} }.should eq([{"moved", "destination"}, {"removed", nil}])
      preview.alias_changes.map { |item| {item.id, item.before_target, item.after_target} }.should eq(
        [{"moved", nil, "destination"}, {"read-moved", "moved", "destination"}, {"read-removed", "removed", nil}])
      store.read.receive.value!.revision.should eq(before.revision)
      store.retired_id("removed").receive.value!.should be_nil
      store.migration_receipt(token).receive.value!.should be_nil

      receipt = store.migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token).receive.value!
      receipt.plan_sha256.should eq(preview.sha256)
      reopened = Porting::SQLiteStore.open(directory).receive.value!
      after = reopened.read.receive.value!
      after.revision.should eq(receipt.after_revision)
      after.seed_json.should eq(seed)
      after.inventory.rows.map(&.id).should eq(%w[exact destination extra-1 extra-2])
      after.inventory.row?("moved").should be_nil
      after.inventory.resolve?("moved").try(&.id).should eq("destination")
      after.inventory.resolve?("read-moved").try(&.decision.notes).should eq("reviewed claim")
      after.inventory.resolve?("read-removed").should be_nil
      after.inventory.row?("destination").try(&.decision.recorded_status).should eq("ported")
      after.inventory.row?("exact").try(&.decision.recorded_status).should eq("partial")
      %w[extra-1 extra-2].each do |id|
        row = after.inventory.row?(id) || raise "Expected added declaration #{id}"
        row.decision.recorded_status.should eq("missing")
        row.references.should be_empty
      end
      raw = Porting::Inventory::JSONDocument.export(after.inventory)
      %w[2.3000000000000000000007 1.00000000000000000123 1.230000000000000000007E-42 2.01234567890123456789 -0.000e+03 7.000000000000000037 4.000000000000000004].each do |number|
        raw.should contain(number)
      end
      current_manifest = reopened.baseline_manifest.receive.value!
      current_manifest.try(&.content).should eq(request.new_manifest.content)
      reopened.baseline_manifest(request.old_manifest.sha256).receive.value!.try(&.content).should eq(request.old_manifest.content)
      reopened.retired_id("removed").receive.value!.try(&.payload).to_s.should contain("skipped")
      reopened.retired_id("moved").receive.value!.try(&.replacement_id).should eq("destination")
      history = reopened.migration_history(token).receive.value! || raise "Missing migration history"
      history.before_inventory_json.should eq(seed)
      history.after_inventory_json.should eq(raw)
      history.plan.sha256.should eq(preview.sha256)
      reopened.receipt(token).receive.failure?.try(&.code).should eq(Fault::OperationConflict)
      reopened.completion_receipt(token).receive.failure?.try(&.code).should eq(Fault::OperationConflict)
      reopened.history(token).receive.value!.try(&.id).should eq("moved")
      reopened.migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token).receive.value!.should eq(receipt)

      edit = Porting::UpdatePatch.new(notes: "new note")
      %w[moved read-moved removed read-removed].each do |id|
        reopened.update_id(id, edit, expected_revision: after.revision, operation_id: migration_token("edit #{id}"))
          .receive.failure?.try(&.code).should eq(Fault::MissingID)
      end
      baseline = reopened.update_id("destination", edit, expected_revision: after.revision, operation_id: migration_token("live edit")).receive.value!
      baseline.baseline_sha256.should eq(after.baseline_sha256)
      baseline.baseline_sha256.should_not eq(before.baseline_sha256)
      reopened.migrate_id("moved", "destination", review, expected_revision: baseline.after_revision, operation_id: migration_token("obsolete"))
        .receive.failure?.try(&.code).should eq(Fault::BaselineMismatch)

      rows = MigrationFixture::NEW_ROWS.sub(%q("id":"destination"), %q("id":"read-removed"))
      successor = MigrationFixture.decode(MigrationFixture.json("invalid alias reuse", rows)).value!
      next_refresh = MigrationFixture::Refresh::Request.new(request.new_manifest, successor)
      reuse = MigrationFixture.review(next_refresh, mappings: [M9::Mapping.new("destination", "read-removed")])
      reopened.migrate_id("destination", "read-removed", reuse, expected_revision: baseline.after_revision, operation_id: migration_token("reuse deactivated alias"))
        .receive.failure?.try(&.code).should eq(Fault::IdentityConflict)
    end
  end

  it "requires explicit full-proposal approval, rejects stale revisions and blocks incompatible exact IDs" do
    migration_fixture do |parent|
      refresh = MigrationFixture.request
      directory = File.join(parent, "project")
      store = Porting::SQLiteStore.seed(directory, MigrationFixture.seed, refresh_baseline: refresh.old_manifest).receive.value!
      current = store.read.receive.value!
      token = migration_token("not approved")
      expect_raises(Porting::ProjectError, "exact refresh proposal") do
        MigrationFixture.review(refresh, proposal_sha256: "0" * 64)
      end
      expect_raises(Porting::ProjectError, "distinct retired exact IDs") do
        MigrationFixture.review(refresh, mappings: [M9::Mapping.new("moved", "exact")])
      end
      expect_raises(Porting::ProjectError, "distinct retired exact IDs") do
        MigrationFixture.review(refresh, mappings: [M9::Mapping.new("moved", "destination"), M9::Mapping.new("removed", "destination")])
      end
      store.migrate_id("removed", "extra-1", MigrationFixture.review(refresh), expected_revision: current.revision, operation_id: token)
        .receive.failure?.try(&.code).should eq(Fault::InvalidMigration)
      stale = Porting::Revision.new(current.revision.project_id, current.revision.number + 1)
      store.migrate_id("moved", "destination", MigrationFixture.review(refresh), expected_revision: stale, operation_id: token)
        .receive.failure?.try(&.code).should eq(Fault::RevisionConflict)

      rows = MigrationFixture::NEW_ROWS.sub(%q("name":"original"), %q("name":"different subject"))
      different = MigrationFixture.decode(MigrationFixture.json("different", rows)).value!
      conflict = MigrationFixture::Refresh::Request.new(refresh.old_manifest, different)
      store.migrate_id("moved", "destination", MigrationFixture.review(conflict), expected_revision: current.revision, operation_id: token)
        .receive.failure?.try(&.code).should eq(Fault::IdentityConflict)
      store.read.receive.value!.revision.should eq(current.revision)
      store.migration_receipt(token).receive.value!.should be_nil
    end
  end

  it "publishes retire-only proposals with an empty review mapping and nil new id" do
    migration_fixture do |parent|
      old_manifest = MigrationFixture.request.old_manifest
      rows = %([{"id":"exact","subject":{"kind":"method","name":"original"},"decision":{"recorded_status":"missing"}}])
      successor = MigrationFixture.decode(MigrationFixture.json("retire-only", rows)).value!
      refresh = MigrationFixture::Refresh::Request.new(old_manifest, successor)
      review = MigrationFixture.review(refresh, mappings: [] of M9::Mapping)
      directory = File.join(parent, "project")
      store = Porting::SQLiteStore.seed(directory, MigrationFixture.seed, refresh_baseline: old_manifest).receive.value!
      before = store.read.receive.value!
      token = migration_token("retire-only")
      preview = store.dry_run_migrate_id("moved", nil, review, expected_revision: before.revision, operation_id: token).receive.value!
      preview.mappings.should be_empty
      preview.additions.should be_empty
      preview.retirements.map { |item| {item.id, item.replacement_id} }.should eq([{"moved", nil}, {"removed", nil}])

      receipt = store.migrate_id("moved", nil, review, expected_revision: before.revision, operation_id: token).receive.value!
      receipt.new_id.should be_nil
      reopened = Porting::SQLiteStore.open(directory).receive.value!
      after = reopened.read.receive.value!
      after.inventory.rows.map(&.id).should eq(["exact"])
      after.inventory.row?("exact").try(&.decision.recorded_status).should eq("partial")
      after.inventory.row?("moved").should be_nil
      reopened.retired_id("moved").receive.value!.try(&.replacement_id).should be_nil
      reopened.retired_id("removed").receive.value!.try(&.replacement_id).should be_nil
      reopened.migrate_id("moved", nil, review, expected_revision: before.revision, operation_id: token).receive.value!.should eq(receipt)
      reopened.migration_history(token).receive.value!.not_nil!.plan.mappings.should be_empty
    end
  end

  it "accepts multiple distinct reviewed pairs and extends reviewed alias chains without cycles" do
    migration_fixture do |parent|
      refresh = MigrationFixture.request
      review = MigrationFixture.review(refresh, mappings: [M9::Mapping.new("moved", "destination"), M9::Mapping.new("removed", "extra-2")])
      directory = File.join(parent, "project")
      store = Porting::SQLiteStore.seed(directory, MigrationFixture.seed, refresh_baseline: refresh.old_manifest).receive.value!
      original = store.read.receive.value!
      token = migration_token("two reviewed pairs")
      receipt = store.migrate_id("moved", "destination", review, expected_revision: original.revision, operation_id: token).receive.value!
      first = store.read.receive.value!
      first.inventory.resolve?("read-removed").try(&.decision.recorded_status).should eq("skipped")
      first.inventory.row?("extra-1").try(&.decision.recorded_status).should eq("missing")
      changing_a_review = MigrationFixture.review(refresh, reviewer: "another maintainer", mappings: review.mappings)
      store.migrate_id("moved", "destination", changing_a_review, expected_revision: original.revision, operation_id: token)
        .receive.failure?.try(&.code).should eq(Fault::OperationConflict)

      %w[moved read-moved].each do |reserved|
        rows = MigrationFixture::NEW_ROWS.sub(%q("id":"destination"), %Q("id":"#{reserved}"))
        next_manifest = MigrationFixture.decode(MigrationFixture.json("invalid-repeated-id", rows)).value!
        next_refresh = MigrationFixture::Refresh::Request.new(refresh.new_manifest, next_manifest)
        attempt = MigrationFixture.review(next_refresh, mappings: [M9::Mapping.new("destination", reserved)])
        store.migrate_id("destination", reserved, attempt, expected_revision: receipt.after_revision, operation_id: migration_token("reuse #{reserved}"))
          .receive.failure?.try(&.code).should eq(Fault::IdentityConflict)
      end

      rows = MigrationFixture::NEW_ROWS.sub(%q("id":"destination"), %q("id":"final"))
      fields = Porting::RawJSON.object(MigrationFixture.json("second migration", rows, parser: "tree-sitter", parser_version: "9"))
      fields["aliases"] = %([{"legacy_id":"candidate-alias","target_id":"final","provenance":"candidate artifact"}])
      final = MigrationFixture.decode(Porting::RawJSON.write_object(fields)).value!
      continuing = MigrationFixture::Refresh::Request.new(refresh.new_manifest, final)
      chain = MigrationFixture.review(continuing, mappings: [M9::Mapping.new("destination", "final")])
      second = store.migrate_id("destination", "final", chain, expected_revision: receipt.after_revision, operation_id: migration_token("extend alias chain")).receive.value!
      inventory = store.read.receive.value!.inventory
      inventory.resolve?("read-moved").try(&.id).should eq("final")
      inventory.resolve?("candidate-alias").should be_nil
      inventory.schema.baseline.try(&.parser_mode).should eq("tree-sitter")
      store.retired_id("moved").receive.value!.try(&.replacement_id).should eq("destination")
      store.retired_id("destination").receive.value!.try(&.replacement_id).should eq("final")
      second.before_revision.should eq(receipt.after_revision)
    end
  end

  it "retains the byte-exact legacy seed archive when first publishing a new baseline" do
    migration_fixture do |parent|
      tsv = "# source_id\tkind\tstatus\tcrystal_refs\ttarget_symbol\ttest_refs\tnotes\r\n# kinds=method\r\nold\tmethod\tpartial\ttarget\t\ttest.sh\tlegacy bytes\r\n"
      inventory = Porting::Inventory::LegacyTSV.decode(tsv, "fixture.tsv").as(Porting::Inventory::ReadSuccess).snapshot
      imported = Porting::RawJSON.object(Porting::Inventory::JSONDocument.export(inventory))
      old_json = MigrationFixture.json("legacy", imported["rows"])
      source_fields = Porting::RawJSON.object(old_json)
      source_fields["legacy_tsv"] = imported["legacy_tsv"]
      seed = Porting::RawJSON.write_object(source_fields)
      other_rows = %([{"id":"new","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}}])
      refresh = MigrationFixture::Refresh::Request.new(MigrationFixture.decode(old_json).value!,
        MigrationFixture.decode(MigrationFixture.json("new baseline", other_rows)).value!)
      review = MigrationFixture.review(refresh, mappings: [M9::Mapping.new("old", "new")])
      directory = File.join(parent, "archive")
      store = Porting::SQLiteStore.seed(directory, seed, refresh_baseline: refresh.old_manifest).receive.value!
      before = store.read.receive.value!
      before.inventory.legacy_archive.should eq(tsv)
      token = migration_token("migrate legacy fixture")
      store.migrate_id("old", "new", review, expected_revision: before.revision, operation_id: token).receive.value!
      after = store.read.receive.value!
      after.inventory.legacy_archive.should be_nil
      after.seed_json.should eq(seed)
      after.inventory.row?("new").try(&.decision.notes).should eq("legacy bytes")
      store.migration_history(token).receive.value!.try(&.before_inventory_json).should eq(seed)
    end
  end

  it "keeps v2 evidence and completion history under the original baseline and requires fresh evidence after publication" do
    pending! "Unix process groups are unsupported on this platform" unless Porting::Verification::ProcessRunner.supported?
    migration_fixture do |parent|
      CompletionFixture.write_workspace(parent)
      old = MigrationFixture.request
      directory = File.join(parent, "project")
      v2 = Porting::SQLiteStore.seed(directory, MigrationFixture.seed, completion: true).receive.value!
      initial = v2.read.receive.value!
      refs = Porting::UpdatePatch.decode(%({"references":[{"role":"implementation","scheme":"path","locator":"target"},{"role":"test","scheme":"path","locator":"test.sh"}]})).value!
      edit = v2.update_id("exact", refs, expected_revision: initial.revision, operation_id: migration_token("fixture refs")).receive.value!
      profile = CompletionFixture.profile(parent)
      sidecar_dir = File.join(parent, "verification")
      sidecar = Porting::Verification::SQLiteReceiptStore.seed(sidecar_dir, initial.revision.project_id).receive.value!
      verify = CompletionFixture.verifier(v2, parent, store: sidecar)
      exact_evidence = verify.verify("exact", profile, expected_revision: edit.after_revision, check_ids: %w[mapping tests]).receive.value!
      exact_complete = Porting::Completion::Service.new(v2, verify, CompletionFixture.policy(id: "exact"), profile)
      exact_token = migration_token("old exact certificate")
      exact_certificate = exact_complete.complete("exact", evidence: exact_evidence.sha256, expected_revision: edit.after_revision, operation_id: exact_token).receive.value!
      moved_evidence = verify.verify("moved", profile, expected_revision: exact_certificate.after_revision, check_ids: %w[mapping tests]).receive.value!
      moved_complete = Porting::Completion::Service.new(v2, verify, CompletionFixture.policy(id: "moved"), profile)
      moved_token = migration_token("old moved certificate")
      moved_certificate = moved_complete.complete("moved", evidence: moved_evidence.sha256, expected_revision: exact_certificate.after_revision, operation_id: moved_token).receive.value!
      v2.latest_completion("moved").receive.value!.should eq(moved_certificate)
      v2.latest_completion("exact").receive.value!.should eq(exact_certificate)
      old_history = v2.history(moved_token).receive.value!

      upgraded = Porting::SQLiteStore.upgrade_for_refresh(directory, old.old_manifest).receive.value!
      reviewed = MigrationFixture.review(old)
      upgraded.migrate_id("moved", "destination", reviewed, expected_revision: moved_certificate.after_revision, operation_id: moved_token)
        .receive.failure?.try(&.code).should eq(Fault::OperationConflict)
      token = migration_token("move certified identity")
      migrated = upgraded.migrate_id("moved", "destination", reviewed, expected_revision: moved_certificate.after_revision, operation_id: token).receive.value!
      reopened = Porting::SQLiteStore.open(directory).receive.value!
      past_evidence = Porting::Verification::SQLiteReceiptStore.open(sidecar_dir, initial.revision.project_id).receive.value!
      verifier = CompletionFixture.verifier(reopened, parent, store: past_evidence)
      current = reopened.read.receive.value!
      current.inventory.row?("destination").try(&.decision.recorded_status).should eq("ported")
      current.inventory.row?("exact").try(&.decision.recorded_status).should eq("ported")
      %w[moved read-moved destination exact].each { |id| reopened.latest_completion(id).receive.value!.should be_nil }
      reopened.completion_receipt(moved_token).receive.value!.should eq(moved_certificate)
      reopened.completion_receipt(exact_token).receive.value!.should eq(exact_certificate)
      reopened.history(moved_token).receive.value!.should eq(old_history)
      verifier.stored_receipt(moved_evidence.sha256).receive.value!.try(&.to_json).should eq(moved_evidence.to_json)
      verifier.freshness(exact_evidence.sha256, profile).receive.value!.reason.should eq(Porting::Verification::FreshnessReason::LedgerChanged)
      exact_check = Porting::Completion::Service.new(reopened, verifier, CompletionFixture.policy(id: "exact"), profile)
      exact_check.check("exact", evidence: exact_evidence.sha256).receive.value!.ready?.should be_false

      moved_check = Porting::Completion::Service.new(reopened, verifier, CompletionFixture.policy(id: "destination"), profile)
      moved_check.check("destination", evidence: moved_evidence.sha256).receive.value!.ready?.should be_false
      %w[moved read-moved].each do |id|
        moved_check.complete(id, evidence: moved_evidence.sha256, expected_revision: migrated.after_revision, operation_id: migration_token("cannot write #{id}"))
          .receive.failure?.try(&.code).should eq(Fault::MissingID)
      end
      new_evidence = verifier.verify("destination", profile, expected_revision: migrated.after_revision, check_ids: %w[mapping tests]).receive.value!
      new_evidence.inputs.baseline_sha256.should eq(current.baseline_sha256)
      new_evidence.inputs.baseline_sha256.should_not eq(moved_evidence.inputs.baseline_sha256)
      moved_check.complete("destination", evidence: new_evidence.sha256, expected_revision: migrated.after_revision, operation_id: token)
        .receive.failure?.try(&.code).should eq(Fault::OperationConflict)
      new_certificate = moved_check.complete("destination", evidence: new_evidence.sha256, expected_revision: migrated.after_revision, operation_id: migration_token("certify new identity")).receive.value!
      new_certificate.baseline_sha256.should eq(new_evidence.inputs.baseline_sha256)
      moved_check.check("destination").receive.value!.ready?.should be_true
    end
  end

  it "rolls back a failed database statement after staging rows and operation history" do
    migration_fixture do |parent|
      refresh = MigrationFixture.request
      directory = File.join(parent, "project")
      store = Porting::SQLiteStore.seed(directory, MigrationFixture.seed, refresh_baseline: refresh.old_manifest).receive.value!
      before = store.read.receive.value!
      token = migration_token("retry after write failure")
      database = File.join(directory, Porting::SQLiteStore::DATABASE_FILENAME)
      uri = URI.new(scheme: "sqlite3", path: URI.encode_www_form(database))
      DB.connect(uri) do |connection|
        connection.exec("CREATE TRIGGER reject_migration_manifest BEFORE UPDATE OF refresh_manifest_sha256 ON project BEGIN SELECT RAISE(ABORT, 'fixture write failure'); END")
      end
      review = MigrationFixture.review(refresh)
      failure = store.migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token).receive.failure?
      failure.try(&.code).should eq(Fault::StorageFailed)
      failure.try(&.message).to_s.should contain("fixture write failure")
      recovered = Porting::SQLiteStore.open(directory).receive.value!
      assert_no_publication(recovered, before, token)
      DB.connect(uri) { |connection| connection.exec("DROP TRIGGER reject_migration_manifest") }
      receipt = recovered.migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token).receive.value!
      receipt.after_revision.number.should eq(before.revision.number + 1)
    end
  end

  it "rejects corrupt active or pre-existing manifest bytes without changing the pinned ledger" do
    migration_fixture do |parent|
      refresh = MigrationFixture.request
      directory = File.join(parent, "project")
      store = Porting::SQLiteStore.seed(directory, MigrationFixture.seed, refresh_baseline: refresh.old_manifest).receive.value!
      before = store.read.receive.value!
      token = migration_token("verify archived manifest")
      database = File.join(directory, Porting::SQLiteStore::DATABASE_FILENAME)
      uri = URI.new(scheme: "sqlite3", path: URI.encode_www_form(database))
      DB.connect(uri) do |connection|
        connection.exec("UPDATE refresh_manifests SET content = ? WHERE sha256 = ?", "corrupt old content", refresh.old_manifest.sha256)
      end
      review = MigrationFixture.review(refresh)
      store.baseline_manifest.receive.failure?.try(&.code).should eq(Fault::InvalidStore)
      store.dry_run_migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token)
        .receive.failure?.try(&.code).should eq(Fault::InvalidStore)

      DB.connect(uri) do |connection|
        connection.exec("UPDATE refresh_manifests SET content = ? WHERE sha256 = ?", refresh.old_manifest.content, refresh.old_manifest.sha256)
        connection.exec("INSERT INTO refresh_manifests VALUES (?, ?)", refresh.new_manifest.sha256, "corrupt new content")
      end
      store.migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token)
        .receive.failure?.try(&.code).should eq(Fault::InvalidStore)
      DB.connect(uri) { |connection| connection.exec("DELETE FROM refresh_manifests WHERE sha256 = ?", refresh.new_manifest.sha256) }
      assert_no_publication(store, before, token)
    end
  end

  it "recovers every publication effect across process kills before and after COMMIT" do
    migration_fixture do |parent|
      refresh = MigrationFixture.request
      directory = File.join(parent, "project")
      store = Porting::SQLiteStore.seed(directory, MigrationFixture.seed, refresh_baseline: refresh.old_manifest).receive.value!
      before = store.read.receive.value!
      review = MigrationFixture.review(refresh)
      token = migration_token("recover migration")
      preview = store.dry_run_migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token).receive.value!
      binary = MigrationProcess.build(parent)

      child = MigrationProcess.new(binary, "before", directory, before.revision, token)
      begin
        child.line.should eq("before")
        journal = File.join(directory, Porting::SQLiteStore::DATABASE_FILENAME + "-journal")
        File.size(journal).should be > 0
        contender = MigrationProcess.new(binary, "try-once", directory, before.revision, migration_token("other writer"))
        begin
          contender.line.should eq("StorageBusy")
        ensure
          contender.stop
        end
      ensure
        child.stop.success?.should be_false
      end
      rolled_back = Porting::SQLiteStore.open(directory).receive.value!
      assert_no_publication(rolled_back, before, token)

      child = MigrationProcess.new(binary, "after", directory, before.revision, token)
      begin
        child.line.should eq("after")
      ensure
        child.stop.success?.should be_false
      end
      recovered = Porting::SQLiteStore.open(directory).receive.value!
      published = recovered.read.receive.value!
      published.revision.should eq(preview.after_revision)
      published.inventory.provenance.sha256.should eq(preview.after_ledger_sha256)
      published.inventory.resolve?("read-moved").try(&.id).should eq("destination")
      published.inventory.resolve?("read-removed").should be_nil
      recovered.retired_id("moved").receive.value!.try(&.replacement_id).should eq("destination")
      recovered.retired_id("removed").receive.value!.try(&.operation_id).should eq(token)
      recovered.baseline_manifest.receive.value!.try(&.sha256).should eq(refresh.new_manifest.sha256)
      recovered.baseline_manifest(refresh.old_manifest.sha256).receive.value!.try(&.content).should eq(refresh.old_manifest.content)
      recovered.migration_history(token).receive.value!.try(&.plan.sha256).should eq(preview.sha256)
      receipt = recovered.migration_receipt(token).receive.value!
      receipt.try(&.plan_sha256).should eq(preview.sha256)
      recovered.migrate_id("moved", "destination", review, expected_revision: before.revision, operation_id: token).receive.value!.should eq(receipt)
    end
  end
end
