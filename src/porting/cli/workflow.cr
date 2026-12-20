require "./configuration"
require "./inventory_read"
require "./workflow_inputs"

{% if flag?(:porting_sqlite) %}
  require "../sqlite"
  require "../verification/sqlite"
{% end %}
{% if flag?(:porting_process) %}
  require "../verification/process"
{% end %}

module Porting::CLI
  class Workflow
    private alias Fields = WorkflowInputs::Fields
    private EMPTY_FIELDS = {} of String => JSON::Any

    def self.run(command : String, config : Configuration, request : JSON::Any?) : JSON::Any
      new(config).run(command, request)
    rescue error : JSON::ParseException | YAML::ParseException | TypeCastError | KeyError | OverflowError
      raise CommandError.new("invalid_workflow_input", error.message || "Invalid workflow input", 2)
    end

    private def initialize(@config : Configuration)
      @settings = if workflow = @config.workflow
                    WorkflowInputs.object(workflow, "workflow", "verification", "policies", "refresh", "planning")
                  else
                    EMPTY_FIELDS
                  end
    end

    protected def run(command : String, request : JSON::Any?) : JSON::Any
      case command
      when "refresh"
        fields(request, "refresh", optional: true)
        refresh
      when "reconcile"
        fields(request, "reconcile", optional: true)
        reconcile
      when "plan"
        plan(fields(request, "plan", "evidence", optional: true))
      when "initialize"
        initialize_store(request)
      when "update"
        update(fields(request, "update", "id", "expected_revision", "operation_id", "patch", "dry_run"))
      when "migrate"
        migrate(fields(request, "migrate", "old_id", "new_id", "proposal_sha256", "reviewer", "basis",
          "mappings", "expected_revision", "operation_id", "dry_run"))
      when "verify"
        verify(fields(request, "verify", "id", "expected_revision", "check_ids"))
      when "check"
        check(fields(request, "check", "id", "evidence"))
      when "complete"
        complete(fields(request, "complete", "id", "expected_revision", "operation_id", "evidence", "dry_run"))
      else
        raise CommandError.new("unknown_command", "Unknown workflow command #{command.inspect}", 2)
      end
    end

    private def fields(request : JSON::Any?, command : String, *keys, optional : Bool = false) : Fields
      return EMPTY_FIELDS if optional && request.nil?

      WorkflowInputs.object(request, "#{command} request", "version", *keys)
    end

    private def text(fields : Fields, key : String) : String
      WorkflowInputs.text(fields, key)
    end

    private def optional_text(fields : Fields, key : String) : String?
      value = fields[key]?
      return nil if value.nil? || value.raw.nil?

      text(fields, key)
    end

    private def wire(value) : JSON::Any
      JSON.parse(value.to_json)
    end

    private def unavailable(message : String) : NoReturn
      raise CommandError.new("capability_unavailable", message, 3)
    end

    private def refresh_config : Fields
      WorkflowInputs.object(@settings["refresh"]?, "workflow.refresh", "old_manifest", "new_manifest")
    end

    private def manifest(value : JSON::Any) : BaselineRefresh::Manifest
      input = WorkflowInputs.object(value, "baseline manifest reference", "path", "sha256")
      content = File.read(@config.resolve(text(input, "path")))
      BaselineRefresh::Manifest.decode(content, expected_sha256: text(input, "sha256")).value!
    end

    private def refresh_request : BaselineRefresh::Request
      input = refresh_config
      BaselineRefresh::Request.new(manifest(input["old_manifest"]), manifest(input["new_manifest"]))
    end

    private def refresh : JSON::Any
      proposal = refresh_request.proposal
      wire({proposal_sha256: proposal.sha256, proposal: proposal})
    end

    private def policies : Hash(String, Completion::Policy)
      result = {} of String => Completion::Policy
      @settings["policies"]?.try(&.as_a.each do |entry|
        policy = WorkflowInputs.policy(entry)
        if result.has_key?(policy.id)
          raise CommandError.new("invalid_configuration", "Repeated completion policy for #{policy.id.inspect}", 2)
        end
        result[policy.id] = policy
      end)
      result
    end

    private def planning_config : Fields
      WorkflowInputs.object(@settings["planning"]?, "workflow.planning", "scope", "dependencies", "reconciliation")
    end

    private def reconcile : JSON::Any
      settings = planning_config
      snapshot = InventoryRead.snapshot(@config)
      report = WorkflowInputs.reconciliation(settings["reconciliation"], @config, snapshot.inventory)
      result = wire({status: report.status, mappings: report.mappings, surfaces: report.surfaces,
                     divergences: report.divergences, diagnostics: report.diagnostics})
      if report.status.in?(Reconciliation::ReportStatus::NoEvidence, Reconciliation::ReportStatus::Failed)
        raise CommandError.new("reconciliation_unavailable", "Reconciliation produced no usable analysis", 1, result)
      end
      result
    end

    private def plan(input : Fields) : JSON::Any
      settings = planning_config
      scope = settings["scope"].as_a.map(&.as_s)
      if scope.empty? || scope.any?(&.blank?)
        raise CommandError.new("invalid_scope", "Planning requires explicit nonblank inventory IDs", 2)
      end
      project = {% if flag?(:porting_sqlite) %}
                  open_project if @config.inventory.try(&.format) == "sqlite"
                {% else %}
                  nil
                {% end %}
      snapshot = project ? project.read.receive.value! : InventoryRead.snapshot(@config)
      dependencies = WorkflowInputs.dependencies(settings["dependencies"]?)
      reconciliation = settings["reconciliation"]?.try { |value| WorkflowInputs.reconciliation(value, @config, snapshot.inventory) }
      roster = policies
      evidence = input["evidence"]?.try(&.as_h.transform_values(&.as_s)) || {} of String => String
      retirements = if project && snapshot.inventory.document_field?("baseline").try(&.[BaselineRefresh::Manifest::ACTIVE_FINGERPRINT_FIELD]?)
                      planning_retirements(project, scope, dependencies, roster.keys)
                    else
                      [] of Migration::RetiredIdentity
                    end
      assessments = if evidence.empty?
                      [] of Completion::Assessment
                    else
                      {% if flag?(:porting_sqlite) && flag?(:porting_process) %}
                        active_project = project || unavailable("Planning with verification evidence requires a seeded SQLite project")
                        planning_assessments(active_project, snapshot.revision, roster, evidence)
                      {% else %}
                        unavailable("Planning with verification evidence requires process and SQLite backends")
                      {% end %}
                    end
      if project && (current = project.read.receive.value!.revision) != snapshot.revision
        ProjectError.raise_for(FailureCode::RevisionConflict, "Project changed while capturing planning inputs", current)
      end
      proposal = Planning.plan(Planning::Inputs.new(snapshot, scope: scope, dependencies: dependencies,
        reconciliation: reconciliation, assessments: assessments, policies: roster.transform_values(&.sha256),
        retirements: retirements)).receive
      if proposal.units.empty?
        raise CommandError.new("unknown_scope", "No supplied planning ID resolves to active work", 1, wire(proposal))
      end
      wire(proposal)
    end

    {% if flag?(:porting_sqlite) %}
      private def sqlite_path : String
        inventory = @config.inventory
        unless inventory && inventory.format == "sqlite"
          unavailable("This command requires an explicitly configured SQLite inventory")
        end
        inventory.path
      end

      private def open_project : SQLiteStore
        SQLiteStore.open(sqlite_path).receive.value!
      end

      private def initialize_store(request : JSON::Any?) : JSON::Any
        input = fields(request, "initialize", "store", "seed", "completion", "reviewed_migration")
        mode = text(input, "store")
        case mode
        when "project"
          initialize_project(input)
        when "receipts"
          fields(request, "initialize receipts", "store")
          revision = open_project.read.receive.value!.revision
          Verification::SQLiteReceiptStore.seed(receipts_path, revision.project_id).receive.value!
          wire({store: mode, revision: revision})
        else
          raise CommandError.new("invalid_workflow_input", "Expected initialize store to be project or receipts", 2)
        end
      end

      private def initialize_project(input : Fields) : JSON::Any
        path = sqlite_path
        seed = File.read(@config.resolve(text(input, "seed")))
        completion = input["completion"]?.try(&.as_bool) || false
        reviewed_migration = input["reviewed_migration"]?.try(&.as_bool) || false
        if reviewed_migration && !completion
          raise CommandError.new("invalid_workflow_input", "Reviewed migration stores also require explicit completion opt-in", 2)
        end
        baseline = manifest(refresh_config["old_manifest"]) if reviewed_migration
        store = SQLiteStore.seed(path, seed, completion: completion, refresh_baseline: baseline).receive.value!
        wire({store: "project", revision: store.read.receive.value!.revision})
      end

      private def expected_revision(input : Fields) : Revision
        WorkflowInputs.decode(Revision, input["expected_revision"], "project revision", "project_id", "number")
      end

      private def operation_id(input : Fields) : OperationID
        OperationID.new(text(input, "operation_id"))
      end

      private def verification_config : Fields
        WorkflowInputs.object(@settings["verification"]?, "workflow.verification", "receipts", "work_directory", "profile")
      end

      private def receipts_path : String
        @config.resolve(text(verification_config, "receipts"))
      end

      private def update(input : Fields) : JSON::Any
        id, revision, token = text(input, "id"), expected_revision(input), operation_id(input)
        patch = UpdatePatch.decode(input["patch"].to_json).value!
        store = open_project
        if input["dry_run"].as_bool
          wire(store.dry_run_update_id(id, patch, expected_revision: revision, operation_id: token).receive.value!)
        else
          wire(store.update_id(id, patch, expected_revision: revision, operation_id: token).receive.value!)
        end
      end

      private def migrate(input : Fields) : JSON::Any
        mappings = input["mappings"].as_a.map do |entry|
          WorkflowInputs.decode(Migration::Mapping, entry, "reviewed identity mapping", "old_id", "new_id")
        end
        review = Migration::Review.new(refresh_request, text(input, "proposal_sha256"), reviewer: text(input, "reviewer"),
          basis: text(input, "basis"), mappings: mappings)
        old_id, new_id = text(input, "old_id"), optional_text(input, "new_id")
        revision, token = expected_revision(input), operation_id(input)
        store = open_project
        if input["dry_run"].as_bool
          plan = store.dry_run_migrate_id(old_id, new_id, review, expected_revision: revision, operation_id: token).receive.value!
          wire({plan_sha256: plan.sha256, plan: plan})
        else
          wire(store.migrate_id(old_id, new_id, review, expected_revision: revision, operation_id: token).receive.value!)
        end
      end

      private def planning_retirements(project : SQLiteStore, scope : Array(String), dependencies : Array(Planning::Dependency),
                                       policy_ids : Array(String)) : Array(Migration::RetiredIdentity)
        ids = scope + policy_ids + dependencies.flat_map { |edge| [edge.dependent_id, edge.prerequisite_id] }
        ids.uniq!.compact_map { |id| project.retired_id(id).receive.value! }
      end
    {% else %}
      private def initialize_store(request : JSON::Any?) : NoReturn
        unavailable("initialize requires the SQLite backend (-Dporting_sqlite)")
      end

      {% for command in [:update, :migrate] %}
        private def {{command.id}}(input : Fields) : NoReturn
          unavailable({{command.stringify}} + " requires the SQLite backend (-Dporting_sqlite)")
        end
      {% end %}
    {% end %}

    {% if flag?(:porting_sqlite) && flag?(:porting_process) %}
      private def verifier(project : SQLiteStore, revision : Revision)
        unless Verification::ProcessRunner.supported?
          unavailable("The verification process backend requires macOS or glibc Linux")
        end
        input = verification_config
        profile = WorkflowInputs.profile(input["profile"], @config)
        receipts = Verification::SQLiteReceiptStore.open(@config.resolve(text(input, "receipts")), revision.project_id).receive.value!
        runner = Verification::ProcessRunner.new
        service = Verification::Verifier.new(project, runner, receipts, work_directory: @config.resolve(text(input, "work_directory")))
        {service, profile}
      end

      private def verify(input : Fields) : JSON::Any
        id, expected = text(input, "id"), expected_revision(input)
        check_ids = input["check_ids"].as_a.map(&.as_s)
        project = open_project
        engine, profile = verifier(project, project.read.receive.value!.revision)
        receipt = engine.verify(id, profile, expected_revision: expected, check_ids: check_ids).receive.value!
        eligible = receipt.evidence?
        result = wire({evidence_sha256: receipt.sha256, eligible: eligible, receipt: receipt})
        unless eligible
          raise CommandError.new("verification_failed", "Verification did not produce eligible evidence. The receipt records the outcome",
            1, result)
        end
        result
      end

      private def policy_for(roster : Hash(String, Completion::Policy), id : String) : Completion::Policy
        roster[id]? || ProjectError.raise_for(FailureCode::InvalidCompletion, "No completion policy for exact ID #{id.inspect}")
      end

      private def check(input : Fields) : JSON::Any
        id = text(input, "id")
        evidence = input["evidence"]?.try(&.as_s)
        project = open_project
        snapshot = project.read.receive.value!
        unless snapshot.inventory.row?(id)
          ProjectError.raise_for(FailureCode::MissingID, "Unknown exact inventory ID #{id.inspect}", snapshot.revision)
        end
        engine, profile = verifier(project, snapshot.revision)
        service = Completion::Service.new(project, engine, policy_for(policies, id), profile)
        assessment = service.check(id, evidence: evidence).receive.value!
        wire({eligible: assessment.ready?, assessment: assessment})
      end

      private def complete(input : Fields) : JSON::Any
        id, evidence = text(input, "id"), text(input, "evidence")
        expected, token = expected_revision(input), operation_id(input)
        project = open_project
        engine, profile = verifier(project, project.read.receive.value!.revision)
        service = Completion::Service.new(project, engine, policy_for(policies, id), profile)
        if input["dry_run"].as_bool
          wire(service.dry_run_complete(id, evidence: evidence, expected_revision: expected, operation_id: token).receive.value!)
        else
          wire(service.complete(id, evidence: evidence, expected_revision: expected, operation_id: token).receive.value!)
        end
      end

      private def planning_assessments(project : SQLiteStore, revision : Revision, roster : Hash(String, Completion::Policy),
                                       evidence : Hash(String, String)) : Array(Completion::Assessment)
        engine, profile = verifier(project, revision)
        evidence.map do |id, sha256|
          service = Completion::Service.new(project, engine, policy_for(roster, id), profile)
          service.check(id, evidence: sha256).receive.value!
        end
      end
    {% else %}
      {% for command in [:verify, :check, :complete] %}
        private def {{command.id}}(input : Fields) : NoReturn
          unavailable({{command.stringify}} + " requires process and SQLite backends (-Dporting_process -Dporting_sqlite)")
        end
      {% end %}
    {% end %}
  end
end
