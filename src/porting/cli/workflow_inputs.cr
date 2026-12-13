require "../completion"
require "../planning"

module Porting::CLI
  # Decode transport records through the domain constructors, which own validation
  # and the canonical bytes used to fingerprint verification and policy inputs.
  private module WorkflowInputs
    alias Fields = Hash(String, JSON::Any)

    def self.object(value : JSON::Any?, label : String, *keys) : Fields
      CLI.strict_object(value, label, keys)
    end

    def self.text(fields : Fields, key : String) : String
      CLI.required_string(fields, key)
    end

    def self.decode(type : T.class, value : JSON::Any, label : String, *keys) : T forall T
      object(value, label, *keys)
      T.from_json(value.to_json)
    end

    def self.profile(value : JSON::Any, config : Configuration) : Verification::Profile
      fields = object(value, "verification profile", "digest_version", "id", "version", "inputs", "checks")
      version(fields, "digest_version", Verification::Profile::DIGEST_VERSION)
      inputs = fields["inputs"].as_a.map do |input|
        decode(Verification::Input, input, "verification input", "path", "root", "role")
      end
      checks = fields["checks"].as_a.map { |check| verification_check(check) }
      Verification::Profile.new(text(fields, "id"), text(fields, "version"), config.source_root, config.target_root, inputs, checks)
    end

    def self.policy(value : JSON::Any) : Completion::Policy
      fields = object(value, "completion policy", "digest_version", "id", "version", "source_paths", "targets", "requirements")
      version(fields, "digest_version", Completion::Policy::DIGEST_VERSION)
      Completion::Policy.new(text(fields, "id"), text(fields, "version"),
        source_paths: fields["source_paths"].as_a.map(&.as_s),
        targets: fields["targets"].as_a.map { |link| completion_link(link) },
        requirements: fields["requirements"].as_a.map { |requirement| completion_requirement(requirement) })
    end

    def self.dependencies(value : JSON::Any?) : Array(Planning::Dependency)
      value.try(&.as_a.map { |edge| decode(Planning::Dependency, edge, "planning dependency", "dependent_id", "prerequisite_id") }) ||
        [] of Planning::Dependency
    end

    def self.reconciliation(value : JSON::Any, config : Configuration, inventory : Inventory::Snapshot) : Reconciliation::Report
      fields = object(value, "planning reconciliation", "source", "target", "rules")
      rules = Rules::RuleSet.load(config.resolve(text(fields, "rules")))
      unless rules.version == 1
        raise CommandError.new("invalid_configuration", "Unsupported reconciliation rules version", 2)
      end
      source = declarations(config.resolve(text(fields, "source")))
      target = declarations(config.resolve(text(fields, "target")))
      Reconciliation.reconcile(source, target, rules, inventory)
    end

    private def self.declarations(path : String) : Reconciliation::Snapshot
      fields = object(CLI.versioned_json(File.read(path), "declaration snapshot"), "declaration snapshot", "version", "entities", "contains")
      entities = fields["entities"].as_a.map do |entity|
        item = object(entity, "declaration", "id", "name", "kind", "file", "qualified_name", "signature")
        Reconciliation::Entity.new(text(item, "id"), text(item, "name"), text(item, "kind"), text(item, "file"),
          optional_string(item, "qualified_name"), optional_string(item, "signature"))
      end
      contains = fields["contains"]?.try(&.as_a.map do |edge|
        item = object(edge, "declaration containment", "parent", "child")
        Reconciliation::Containment.new(text(item, "parent"), text(item, "child"))
      end)
      Reconciliation::Snapshot.new(entities, contains || [] of Reconciliation::Containment)
    end

    private def self.optional_string(fields : Fields, key : String) : String?
      fields[key]?.try { |value| value.as_s unless value.raw.nil? }
    end

    private def self.verification_check(value : JSON::Any) : Verification::Check
      fields = object(value, "verification check", "id", "tool", "argv", "selections", "environment", "working_root",
        "working_path", "timeout_nanoseconds", "output_limit", "collection_protocol")
      version(fields, "collection_protocol", Verification::Collection::VERSION)
      tool = decode(Verification::Tool, fields["tool"], "verification tool", "executable", "version")
      argv = fields["argv"].as_a.map do |argument|
        decode(Verification::Argument, argument, "verification argument", "root", "value")
      end
      selections = fields["selections"].as_a.map { |selection| verification_selection(selection) }
      Verification::Check.new(text(fields, "id"), tool, argv, selections,
        environment: fields["environment"].as_h.transform_values(&.as_s),
        working_root: Verification::Root.from_json(fields["working_root"].to_json), working_path: text(fields, "working_path"),
        timeout: Time::Span.new(nanoseconds: fields["timeout_nanoseconds"].as_i64), output_limit: fields["output_limit"].as_i)
    end

    private def self.verification_selection(value : JSON::Any) : Verification::Selection
      decode(Verification::Selection, value, "verification selection", "id", "granularity")
    end

    private def self.completion_link(value : JSON::Any) : Completion::Link
      fields = object(value, "completion policy link", "role", "locator", "scheme", "path", "root")
      reference = Inventory::Reference.new(text(fields, "role"), text(fields, "locator"), text(fields, "scheme"))
      Completion::Link.new(reference, text(fields, "path"), Verification::Root.from_json(fields["root"].to_json))
    end

    private def self.completion_requirement(value : JSON::Any) : Completion::Requirement
      fields = object(value, "completion proof requirement", "criterion", "check_id", "selection", "link")
      criterion = Completion::Criterion.from_json(fields["criterion"].to_json)
      link = fields["link"]?.try { |item| completion_link(item) unless item.raw.nil? }
      Completion::Requirement.new(criterion, text(fields, "check_id"), verification_selection(fields["selection"]), link)
    end

    private def self.version(fields : Fields, key : String, expected : Int32) : Nil
      return if fields[key]?.try(&.as_i?) == expected

      raise CommandError.new("invalid_configuration", "Expected #{key} #{expected}", 2)
    end
  end
end
