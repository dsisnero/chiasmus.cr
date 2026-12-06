require "../identity"
require "./model"

module Porting::Inventory
  # Compatibility projection used by the existing parity CLI and library.
  record LegacyRow,
    source_id : String,
    kind : String,
    status : String,
    crystal_refs : String,
    notes : String,
    target_symbol : String = "",
    test_refs : String = "" do
    def source_file : String?
      Identity::LegacyID.new(source_id).legacy_parts?.try(&.first)
    end

    def source_name : String
      Identity::LegacyID.new(source_id).legacy_name
    end
  end

  # Legacy TSV compatibility and lossless archival adapter.
  module LegacyTSV
    FIELDS     = {"source_id", "kind", "status", "crystal_refs", "target_symbol", "test_refs", "notes"}
    REFERENCES = { {"crystal_refs", "implementation"}, {"target_symbol", "target_symbol"}, {"test_refs", "test"} }

    # The historical loader accepts positional rows, including duplicate IDs.
    # It raises the original row error for fewer than five columns.
    def self.read_legacy(input : IO, source : String) : Array(LegacyRow)
      rows = [] of LegacyRow
      Layout.each_entry(input) do |line, _position, columns|
        next unless columns
        raise "Malformed row in #{source}: #{line}" if columns.size < 5

        fields = Layout.positional_fields(columns)
        rows << LegacyRow.new(
          source_id: columns[0],
          kind: columns[1],
          status: columns[2],
          crystal_refs: empty_to_dash(columns[3]),
          notes: empty_to_dash(fields["notes"]),
          target_symbol: fields["target_symbol"]?.try(&.strip) || "",
          test_refs: fields["test_refs"]?.try(&.strip) || "",
        )
      end
      rows
    end

    # Reads a strict snapshot while preserving column order, comments and bytes.
    # A declared column header gives names to the typed projection.
    def self.decode(content : String, source : String) : ReadResult
      unless content.valid_encoding?
        return ReadFailure.new(Diagnostic.new(DiagnosticCode::MalformedInput, source, "Expected UTF-8 TSV"))
      end

      Reader.new(content, source).decode
    rescue error : Invalid
      ReadFailure.new(error.diagnostic)
    end

    # Returns the source TSV bytes when the snapshot carries a legacy archive.
    def self.export(snapshot : Snapshot) : String?
      snapshot.legacy_archive
    end

    private module Layout
      def self.each_entry(input : IO, & : String, Int32, Array(String)? ->) : Nil
        input.each_line.with_index(1) do |line, position|
          stripped = line.strip
          next if stripped.empty?

          columns = line.rstrip("\n").split('\t', remove_empty: false) unless stripped.starts_with?('#')
          yield line, position, columns
        end
      end

      # Five columns meant notes in the fifth position. Six and seven still
      # project those same cells as notes. The eighth column signals shifted notes.
      def self.positional_fields(columns : Array(String)) : Hash(String, String)
        fields = {
          "source_id"    => columns[0],
          "kind"         => columns[1],
          "status"       => columns[2],
          "crystal_refs" => columns[3],
          "notes"        => columns[columns.size >= 8 ? 6 : 4],
        }
        fields["target_symbol"] = columns[4] if columns.size >= 6
        fields["test_refs"] = columns[5] if columns.size >= 7
        fields
      end
    end

    private def self.empty_to_dash(value : String) : String
      stripped = value.strip
      stripped.empty? ? "-" : stripped
    end

    private class ImportedSnapshot < Snapshot
      def initialize(rows : Array(Row), schema : Schema, provenance : Provenance, @content : String, @header : Array(String)?)
        super(rows, schema, provenance)
      end

      def legacy_archive : String
        @content
      end

      def legacy_header : Array(String)?
        @header.try(&.dup)
      end
    end

    # Per-read state for declared legacy columns and kinds.
    private class Reader
      @positions : Array(Tuple(String, Int32))? = nil
      @header : Array(String)? = nil
      @declared_kinds : Array(String)? = nil

      def initialize(@content : String, @source : String)
      end

      def decode : ReadResult
        rows = [] of Row
        Layout.each_entry(IO::Memory.new(@content)) do |line, position, columns|
          if columns
            rows << row(columns, position)
          else
            declare(line, position, rows.empty?)
          end
        end
        provenance = Provenance.for_content(Format::LegacyTSV, @source, @content)
        schema = Schema.new(declared_kinds: @declared_kinds)
        ReadSuccess.new(ImportedSnapshot.new(rows, schema, provenance, @content, @header))
      end

      private def declare(line : String, position : Int32, before_rows : Bool) : Nil
        if values = line.lchop?("# kinds=")
          invalid("Kind declaration must precede rows", position) unless before_rows
          invalid("Duplicate kind declaration", position) if @declared_kinds
          kinds = values.split(',').map!(&.strip)
          unless kinds.all?(&.matches?(/\A[[:alnum:]_.-]+\z/))
            invalid("Malformed kind declaration", position)
          end
          invalid("Repeated kind in declaration", position) if kinds.uniq.size != kinds.size
          @declared_kinds = kinds
        elsif line.starts_with?("# source_id\t")
          invalid("Column declaration must precede rows", position) unless before_rows
          invalid("Duplicate column declaration", position) if @positions
          header = line.lchop("# ").split('\t')
          declared = header.each_with_index.select { |name, _| FIELDS.includes?(name) }.to_a
          names = declared.map(&.first)
          if names.uniq.size != names.size || !names.includes?("kind") || !names.includes?("status")
            invalid("Malformed column declaration", position)
          end
          @header = header
          @positions = declared
        end
      end

      private def row(columns : Array(String), position : Int32) : Row
        fields = if declared = @positions
                   declared.compact_map do |name, index|
                     columns[index]?.try { |value| {name, value} }
                   end.to_h
                 else
                   invalid("Expected at least five columns", position) if columns.size < 5
                   Layout.positional_fields(columns)
                 end
        source_id = fields["source_id"]?
        kind = fields["kind"]?
        status = fields["status"]?
        invalid("Expected source_id, kind and status columns", position) unless source_id && kind && status

        notes = fields["notes"]?
        references = REFERENCES.compact_map do |column, role|
          fields[column]?.try { |locator| Reference.new(role, locator, "legacy-tsv-cell") }
        end
        decision = {"recorded_status" => status}
        decision["notes"] = notes if notes
        document = {
          "id"         => JSON::Any.new(source_id),
          "subject"    => object({"kind" => kind}),
          "decision"   => object(decision),
          "references" => JSON::Any.new(references.map { |reference| object({"role" => reference.role, "locator" => reference.locator, "scheme" => reference.scheme}) }),
        }
        Row.new(document, position, @source, columns)
      end

      private def object(fields : Hash(String, String)) : JSON::Any
        JSON::Any.new(fields.transform_values { |value| JSON::Any.new(value) })
      end

      private def invalid(message : String, position : Int32) : NoReturn
        raise Invalid.new(Diagnostic.new(DiagnosticCode::MalformedInput, @source, message, position))
      end
    end
  end
end
