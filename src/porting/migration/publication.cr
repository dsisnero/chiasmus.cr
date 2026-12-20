module Porting::Migration
  # :nodoc:
  class Publication
    @old_rows : Hash(String, String)
    @updated_rows : Hash(String, String)
    @inserted_rows : Hash(String, String)

    getter history : History
    getter changeset : Changeset
    getter envelope_json : String

    def initialize(@request : Request, snapshot : ProjectSnapshot)
      proposal = @request.review.proposal
      ensure_compatible!(proposal)
      before_json = Inventory::JSONDocument.export(snapshot.inventory)
      envelope = RawJSON.object(before_json)
      payloads = RawJSON.array(envelope.delete("rows") || raise "Validated inventory omitted rows")
      @old_rows = snapshot.inventory.to_h { |row| {row.id, payloads[row.position - 1]} }

      replacements = @request.review.mappings.to_h { |pair| {pair.old_id, pair.new_id} }
      retirements = proposal.retirements.map { |id| Retirement.new(id, replacements[id]?) }
      manifest = @request.review.refresh.new_manifest
      @updated_rows, @inserted_rows = projected_rows(manifest, proposal, replacements)
      alias_changes = project_envelope(envelope, snapshot.inventory.aliases, manifest)
      @envelope_json = RawJSON.write_object(envelope)

      envelope["rows"] = RawJSON.write_array(@updated_rows.values + @inserted_rows.values)
      after_json = RawJSON.write_object(envelope)
      plan = Plan.new(@request, before_json, after_json, @updated_rows.keys + @inserted_rows.keys,
        proposal.additions - replacements.values, retirements, alias_changes)
      @history = History.new(plan, before_json, after_json)
      after_row = if new_id = @request.new_id
                    @inserted_rows[new_id]
                  else
                    @old_rows[@request.old_id]
                  end
      @changeset = Changeset.new(@request.old_id, plan.before_revision, plan.after_revision,
        @old_rows[@request.old_id], after_row)
    end

    def updated_rows : Hash(String, String)
      @updated_rows.dup
    end

    def inserted_rows : Hash(String, String)
      @inserted_rows.dup
    end

    def new_alias_ids : Array(String)
      @history.plan.mappings.map(&.old_id)
    end

    private def ensure_compatible!(proposal : BaselineRefresh::Proposal) : Nil
      unless proposal.identity_conflicts.empty?
        message = "Same exact ID has incompatible old/new subjects: #{proposal.identity_conflicts.join(", ")}"
        ProjectError.raise_for(FailureCode::IdentityConflict, message, @request.expected_revision)
      end
    end

    private def projected_rows(manifest : BaselineRefresh::Manifest, proposal : BaselineRefresh::Proposal,
                               replacements : Hash(String, String)) : {Hash(String, String), Hash(String, String)}
      survivors = proposal.survivors.to_set
      updated = {} of String => String
      @old_rows.each do |id, raw|
        updated[id] = carry_row(raw, manifest.payload(id)) if survivors.includes?(id)
      end
      sources = replacements.invert
      inserted = proposal.additions.to_h do |id|
        next_raw = manifest.payload(id)
        old = sources[id]?
        {id, old ? carry_row(@old_rows[old], next_raw) : new_row(next_raw)}
      end
      {updated, inserted}
    end

    private def carry_row(previous : String, candidate : String) : String
      old_fields = RawJSON.object(previous)
      new_fields = RawJSON.object(candidate)
      old_subject = RawJSON.object(old_fields["subject"])
      new_subject = RawJSON.object(new_fields["subject"])
      # The candidate owns declared identity fields, and explicitly supplied
      # subject extensions. Other subject extensions keep their raw values.
      {"kind", "language", "name"}.each { |key| old_subject.delete(key) unless new_subject.has_key?(key) }
      old_fields["subject"] = RawJSON.write_object(old_subject.merge(new_subject))
      old_fields["id"] = new_fields["id"]
      RawJSON.write_object(old_fields)
    end

    private def new_row(candidate : String) : String
      fields = RawJSON.object(candidate)
      RawJSON.write_object({"id" => fields["id"], "subject" => fields["subject"], "decision" => %({"recorded_status":"missing"})})
    end

    private def project_envelope(envelope : Hash(String, String), previous_aliases : Array(Identity::ReviewedAlias),
                                 manifest : BaselineRefresh::Manifest) : Array(AliasChange)
      baseline = RawJSON.object(manifest.baseline_json)
      baseline[BaselineRefresh::Manifest::ACTIVE_FINGERPRINT_FIELD] = manifest.sha256.to_json
      envelope["baseline"] = RawJSON.write_object(baseline)
      envelope["scope"] = manifest.scope_json
      envelope["kinds"] = manifest.kinds_json
      envelope.delete("legacy_tsv")
      added_aliases = create_aliases
      active_ids = (@updated_rows.keys + @inserted_rows.keys).to_set
      old_index = Identity::AliasMap.new(previous_aliases)
      all_aliases = previous_aliases + added_aliases
      new_index = Identity::AliasMap.new(all_aliases)
      retained = all_aliases.map(&.legacy_id).select do |id|
        target = new_index.resolve?(id)
        target && active_ids.includes?(target)
      end.to_set
      envelope["aliases"] = RawJSON.write_array(retain_aliases(envelope["aliases"]?, retained) + added_aliases.map(&.to_json))
      alias_changes(old_index, new_index, retained)
    rescue error : Identity::AliasMap::Invalid
      ProjectError.raise_for(FailureCode::IdentityConflict, error.message || "Invalid alias migration", @request.expected_revision)
    end

    private def retain_aliases(raw : String?, retained : Set(String)) : Array(String)
      return [] of String unless raw && raw != "null"

      RawJSON.array(raw).select do |entry|
        retained.includes?(JSON.parse(RawJSON.object(entry)["legacy_id"]).as_s)
      end
    end

    private def create_aliases : Array(Identity::ReviewedAlias)
      review = @request.review
      provenance = {reviewer: review.reviewer, basis: review.basis, operation_id: @request.operation_id.value,
                    old_manifest_sha256: review.proposal.old_manifest_sha256, new_manifest_sha256: review.proposal.new_manifest_sha256,
                    proposal_sha256: review.proposal.sha256}.to_json
      review.mappings.map { |pair| Identity::ReviewedAlias.new(pair.old_id, pair.new_id, provenance) }
    end

    private def alias_changes(old_index : Identity::AliasMap, new_index : Identity::AliasMap, retained : Set(String)) : Array(AliasChange)
      new_index.aliases.map(&.legacy_id).sort!.compact_map do |id|
        before_target = old_index.resolve?(id)
        after_target = new_index.resolve?(id) if retained.includes?(id)
        AliasChange.new(id, before_target, after_target) unless before_target == after_target
      end
    end
  end
end
