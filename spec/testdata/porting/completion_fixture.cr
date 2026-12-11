require "../../../src/porting"
require "../../../src/porting/verification/process"
require "../../../src/porting/verification/sqlite"
require "../../../src/porting/sqlite"

module CompletionFixture
  alias Completion = Porting::Completion
  alias Verification = Porting::Verification

  SEED = <<-JSON
    {"schema_version":1,"baseline":{"source_revision":"fixture-baseline"},"aliases":[{"legacy_id":"alias","target_id":"exact","provenance":"reviewed"}],"rows":[
      {"id":"exact","subject":{"kind":"method"},"decision":{"recorded_status":"in_progress","notes":"preserve this","custom":2.3000000000000000000007},"references":[{"role":"implementation","scheme":"path","locator":"target"},{"role":"test","scheme":"path","locator":"test.sh"}]},
      {"id":"other","subject":{"kind":"method"},"decision":{"recorded_status":"ported"}},
      {"id":"skip","subject":{"kind":"method"},"decision":{"recorded_status":"skipped"}}]}
    JSON

  def self.write_workspace(parent : String) : Nil
    Dir.mkdir(File.join(parent, "source"))
    Dir.mkdir(File.join(parent, "target"))
    File.write(File.join(parent, "source", "source"), "original source")
    File.write(File.join(parent, "target", "target"), "original target")
    File.write(File.join(parent, "target", "configuration"), "review fixture and configuration")
    File.write(File.join(parent, "target", "test.sh"), <<-SH)
      printf '%s\n' '{"version":1,"tests":[{"id":"'"$1"'","collected":'"$2"',"executed":'"$2"',"passed":'"$2"',"skipped":0}]}'
      SH
  end

  def self.profile(parent : String, *, version : String = "1", count : String = "1") : Verification::Profile
    source = File.join(parent, "source")
    target = File.join(parent, "target")
    inputs = [
      Verification::Input.new(Verification::Root::Source, Verification::InputRole::Source, "source"),
      Verification::Input.new(Verification::Root::Target, Verification::InputRole::Target, "target"),
      Verification::Input.new(Verification::Root::Target, Verification::InputRole::Test, "test.sh"),
      Verification::Input.new(Verification::Root::Target, Verification::InputRole::Configuration, "configuration"),
    ]
    checks = ["mapping", "tests", "surface", "oracle", "review"].map do |name|
      selection = Verification::Selection.new(name, Verification::Granularity::Case)
      Verification::Check.new(name, Verification::Tool.new("/bin/sh", "fixture"),
        [Verification::Argument.new("test.sh", Verification::Root::Target), Verification::Argument.new(name), Verification::Argument.new(count)],
        [selection])
    end
    Verification::Profile.new("fixture", version, source, target, inputs, checks)
  end

  def self.policy(*, id : String = "exact", version : String = "1", tests_granularity : Verification::Granularity = Verification::Granularity::Case,
                  tests_selection : String = "tests", empty_sources : Bool = false, all_checks : Bool = false) : Completion::Policy
    target = Completion::Link.new(Porting::Inventory::Reference.new("implementation", "target", "path"), "target")
    test = Completion::Link.new(Porting::Inventory::Reference.new("test", "test.sh", "path"), "test.sh")
    requirements = [
      Completion::Requirement.new(Completion::Criterion::ReviewedMapping, "mapping", Verification::Selection.new("mapping", Verification::Granularity::Case)),
      Completion::Requirement.new(Completion::Criterion::ExecutedTest, "tests", Verification::Selection.new(tests_selection, tests_granularity), test),
    ]
    if all_checks
      {Completion::Criterion::Surface, Completion::Criterion::Oracle, Completion::Criterion::Review}.each do |criterion|
        name = criterion.to_s.downcase
        requirements << Completion::Requirement.new(criterion, name, Verification::Selection.new(name, Verification::Granularity::Case))
      end
    end
    Completion::Policy.new(id, version, source_paths: empty_sources ? [] of String : ["source"],
      targets: [target], requirements: requirements)
  end

  def self.verifier(ledger : Porting::Project, parent : String, *, runner : Verification::Runner = Verification::ProcessRunner.new,
                    store : Verification::ReceiptStore = Verification::MemoryReceiptStore.new) : Verification::Verifier
    Verification::Verifier.new(ledger, runner, store, work_directory: parent)
  end

  def self.remove(path : String) : Nil
    if File.info?(path, follow_symlinks: false).try(&.directory?)
      Dir.each_child(path) { |child| remove(File.join(path, child)) }
      Dir.delete(path)
    else
      File.delete?(path)
    end
  end
end
