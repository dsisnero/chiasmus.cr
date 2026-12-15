module Porting::Completion
  # A ledger reference matched exactly and tied to a file in the captured input closure.
  record Link, reference : Inventory::Reference, path : String, root : Verification::Root = Verification::Root::Target do
    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "role", reference.role
        json.field "locator", reference.locator
        json.field "scheme", reference.scheme
        json.field "path", path
        json.field "root", root
      end
    end
  end

  # A configured collector contract for one precise check and selection.
  # Executed tests must also bind an exact ledger test reference.
  record Requirement, criterion : Criterion, check_id : String, selection : Verification::Selection, link : Link? = nil do
    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "criterion", criterion
        json.field "check_id", check_id
        json.field "selection", selection
        json.field "link", link
      end
    end

    def finding(status : Status, message : String, check_status : Verification::CheckStatus? = nil) : Finding
      Finding.new(criterion, status, message, check_id: check_id, selection: selection, check_status: check_status)
    end
  end

  # Explicit completion policy for one exact inventory ID. The versioned
  # digest includes each required source file, reference and proof selection.
  class Policy
    DIGEST_VERSION = 1
    getter id : String
    getter version : String
    getter sha256 : String

    @source_paths : Array(String)
    @targets : Array(Link)
    @requirements : Array(Requirement)

    def initialize(@id : String, @version : String, *, source_paths : Enumerable(String),
                   targets : Enumerable(Link), requirements : Enumerable(Requirement))
      @source_paths = source_paths.to_a.dup
      @targets = targets.to_a.dup
      @requirements = requirements.to_a.dup
      validate!
      @sha256 = Digest::SHA256.hexdigest(to_json)
    end

    def source_paths : Array(String)
      @source_paths.dup
    end

    def targets : Array(Link)
      @targets.dup
    end

    def requirements : Array(Requirement)
      @requirements.dup
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "digest_version", DIGEST_VERSION
        json.field "id", @id
        json.field "version", @version
        json.field "source_paths", @source_paths
        json.field "targets", @targets
        json.field "requirements", @requirements
      end
    end

    # Pure evaluation of claims and evidence already loaded by the assessor.
    def evaluate(id : String, snapshot : ProjectSnapshot, profile : Verification::Profile,
                 evidence : String?, receipt : Verification::Receipt?, verification : Finding) : Assessment
      row = snapshot.inventory.row?(id)
      unless row
        return assessment(id, snapshot, evidence, [Finding.new(Criterion::Identity, Status::Missing, "Unknown exact inventory ID #{id.inspect}")])
      end
      unless @id == id
        return assessment(id, snapshot, evidence, [Finding.new(Criterion::Identity, Status::Unmet, "Completion policy does not cover #{id.inspect}")])
      end

      findings = [
        Finding.new(Criterion::Identity, Status::Satisfied, "Exact inventory ID is covered"),
        transition(row),
        baseline(snapshot),
        source(receipt, verification.status),
        target(row, receipt, verification.status),
        verification,
      ]
      {Criterion::ReviewedMapping, Criterion::ExecutedTest}.each do |criterion|
        unless @requirements.any? { |requirement| requirement.criterion == criterion }
          findings << Finding.new(criterion, Status::NoEvidence, "Policy has no required selections for this criterion")
        end
      end
      @requirements.each do |requirement|
        findings << evaluate_requirement(requirement, row, profile, receipt, verification.status)
      end
      assessment(id, snapshot, evidence, findings)
    end

    private def assessment(id : String, snapshot : ProjectSnapshot, evidence : String?, findings : Array(Finding)) : Assessment
      Assessment.new(id, snapshot.revision, @sha256, evidence, findings)
    end

    private def transition(row : Inventory::Row) : Finding
      status = row.decision.recorded_status
      if WorkflowStatus.from_wire?(status).try(&.ordinary?) || status == "ported"
        Finding.new(Criterion::Transition, Status::Satisfied, "Recorded status permits certification")
      else
        Finding.new(Criterion::Transition, Status::Unmet, "Recorded status #{status.inspect} requires a separate decision")
      end
    end

    private def baseline(snapshot : ProjectSnapshot) : Finding
      baseline = snapshot.inventory.schema.baseline
      if baseline && (baseline.source_revision.try { |revision| !revision.blank? } || baseline.source_manifest_sha256)
        Finding.new(Criterion::Baseline, Status::Satisfied, "Inventory declares a source baseline")
      else
        Finding.new(Criterion::Baseline, Status::Missing, "Inventory has no identified source baseline")
      end
    end

    private def source(receipt : Verification::Receipt?, evidence_status : Status) : Finding
      if @source_paths.empty?
        return Finding.new(Criterion::Source, Status::NoEvidence, "Policy has no applicable source files")
      end
      @source_paths.each do |path|
        unless file_captured?(receipt, Verification::Root::Source, Verification::InputRole::Source, path)
          return Finding.new(Criterion::Source, Status::Missing, "No captured source file #{path.inspect}")
        end
      end
      input_finding(Criterion::Source, evidence_status, "Required source files are captured")
    end

    private def target(row : Inventory::Row, receipt : Verification::Receipt?, evidence_status : Status) : Finding
      if @targets.empty?
        return Finding.new(Criterion::Target, Status::NoEvidence, "Policy has no applicable target references")
      end
      @targets.each do |link|
        if message = unsatisfied_link(row, receipt, link, Verification::InputRole::Target)
          return Finding.new(Criterion::Target, Status::Missing, message)
        end
      end
      input_finding(Criterion::Target, evidence_status, "Required target references match captured files")
    end

    private def input_finding(criterion : Criterion, evidence_status : Status, message : String) : Finding
      if evidence_status.stale?
        Finding.new(criterion, Status::Stale, "The captured files no longer certify the current inputs")
      else
        Finding.new(criterion, Status::Satisfied, message)
      end
    end

    private def evaluate_requirement(requirement : Requirement, row : Inventory::Row, profile : Verification::Profile,
                                     receipt : Verification::Receipt?, evidence_status : Status) : Finding
      configured = profile.check?(requirement.check_id)
      unless configured && configured.selections.includes?(requirement.selection)
        return requirement.finding(Status::Unsupported, "Profile lacks the required check and exact selection granularity")
      end
      if link = requirement.link
        if message = unsatisfied_link(row, receipt, link, Verification::InputRole::Test)
          return requirement.finding(Status::Missing, message)
        end
      end
      proof_result(requirement, receipt, evidence_status)
    end

    private def proof_result(requirement : Requirement, receipt : Verification::Receipt?, evidence_status : Status) : Finding
      unless receipt
        return requirement.finding(Status::Missing, "No stored verification receipt for this inventory ID")
      end
      if evidence_status.stale?
        return requirement.finding(Status::Stale, "The stored verification receipt is stale")
      end
      result = receipt.checks.find { |record| record.invocation.check_id == requirement.check_id }
      unless result && result.invocation.selections.includes?(requirement.selection)
        return requirement.finding(Status::Missing, "Receipt omits the required check or exact selection granularity")
      end

      status = case result.status
               when .passed?                                 then Status::Satisfied
               when .unsupported?                            then Status::Unsupported
               when .collection_unknown?, .collection_empty? then Status::NoEvidence
               else                                               Status::Unmet
               end
      requirement.finding(status, "Verification recorded #{result.status.to_s.underscore}", result.status)
    end

    private def unsatisfied_link(row : Inventory::Row, receipt : Verification::Receipt?, link : Link, role : Verification::InputRole) : String?
      unless row.references.includes?(link.reference)
        return "Ledger reference #{link.reference.locator.inspect} is missing or differs from policy"
      end
      unless file_captured?(receipt, link.root, role, link.path)
        return "No captured #{role.to_s.downcase} file #{link.path.inspect} for the exact reference"
      end
      nil
    end

    private def file_captured?(receipt : Verification::Receipt?, root : Verification::Root, role : Verification::InputRole, path : String) : Bool
      return false unless receipt

      receipt.inputs.files.any? { |file| file.input.root == root && file.input.role == role && file.path == path }
    end

    private def validate! : Nil
      Validation.text(@id, "policy inventory ID")
      Validation.text(@version, "policy version")
      Validation.unique(@source_paths, "policy source path")
      @source_paths.each { |path| Validation.path(path) }
      @targets.each do |link|
        unless link.root.target? && link.reference.role.in?("implementation", "target_symbol")
          Validation.invalid("Expected an implementation or target symbol reference in the target root")
        end
        validate_link(link)
      end
      @requirements.each { |requirement| validate_requirement(requirement) }
      if @targets.uniq.size != @targets.size || @requirements.uniq.size != @requirements.size
        Validation.invalid("Repeated completion target or proof requirement")
      end
    end

    private def validate_requirement(requirement : Requirement) : Nil
      Validation.invalid("Unsupported completion proof criterion") unless requirement.criterion.proof?
      Validation.text(requirement.check_id, "required check ID")
      Validation.text(requirement.selection.id, "required selection ID")
      unless Verification::Granularity.values.includes?(requirement.selection.granularity)
        Validation.invalid("Invalid required selection granularity")
      end
      if (link = requirement.link) && requirement.criterion.executed_test? && link.reference.role == "test"
        validate_link(link)
      elsif requirement.criterion.executed_test? || requirement.link
        Validation.invalid("Only executed test requirements bind a required ledger test reference")
      end
    end

    private def validate_link(link : Link) : Nil
      Validation.path(link.path)
      Validation.text(link.reference.locator, "required reference locator")
      Validation.text(link.reference.scheme, "required reference scheme")
      unless Verification::Root.values.includes?(link.root)
        Validation.invalid("Invalid required reference root")
      end
      if link.reference.scheme == "path" && link.reference.locator != link.path
        Validation.invalid("A path reference must identify its captured file exactly")
      end
    end
  end
end
