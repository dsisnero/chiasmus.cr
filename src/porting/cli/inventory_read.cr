require "./configuration"

{% if flag?(:porting_sqlite) %}
  require "../sqlite"
{% end %}

module Porting::CLI::InventoryRead
  extend self

  def snapshot(config : Configuration) : ProjectSnapshot
    selection = config.inventory || CLI.invalid("Select an inventory format and path")
    read_snapshot(selection)
  end

  private def read_snapshot(selection : InventoryConfig) : ProjectSnapshot
    if selection.format == "sqlite"
      {% if flag?(:porting_sqlite) %}
        return SQLiteStore.open(selection.path).receive.value!.read.receive.value!
      {% else %}
        raise CommandError.new("capability_unavailable", "Reading a SQLite project requires -Dporting_sqlite", 3)
      {% end %}
    end

    format = selection.format == "json" ? Inventory::Format::JSON : Inventory::Format::LegacyTSV
    result = Inventory::FileStore.new(selection.path, format).read.receive
    case result
    in Inventory::ReadFailure
      diagnostic = result.diagnostic
      raise CommandError.new(diagnostic.code.to_s.underscore, diagnostic.message, details: JSON.parse({
        source: diagnostic.source, position: diagnostic.position, previous_position: diagnostic.previous_position,
      }.to_json))
    in Inventory::ReadSuccess
      inventory = result.snapshot
      revision = Revision.new("file:#{inventory.provenance.sha256}", 0_i64)
      ProjectSnapshot.new(revision, inventory, Inventory::JSONDocument.export(inventory))
    end
  end

  def run(config : Configuration, request : JSON::Any?) : JSON::Any
    fields = request ? CLI.strict_object(request, "inventory request", {"version", "id"}) : nil
    selection = config.inventory || CLI.invalid("Select an inventory format and path")
    project = read_snapshot(selection)
    inventory = project.inventory
    data = {
      revision:   project.revision,
      provenance: {
        format: selection.format,
        source: inventory.provenance.source,
        sha256: inventory.provenance.sha256,
      },
      row_count: inventory.rows.size,
    }
    if fields && fields.has_key?("id")
      id = CLI.required_string(fields, "id")
      row = inventory.row?(id) || raise CommandError.new("missing_id", "Unknown exact inventory ID #{id.inspect}")
      JSON.parse(data.merge({row: row.fields}).to_json)
    else
      # Keep the full document as text, including exact raw fields and a
      # legacy archive where the adapter supplies one.
      JSON.parse(data.merge({document_json: Inventory::JSONDocument.export(inventory)}).to_json)
    end
  end
end
