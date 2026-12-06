require "./legacy_tsv"
require "./json_document"

module Porting::Inventory
  # An explicitly selected on-disk adapter. Each read owns its file contents.
  class FileStore < LedgerStore
    def initialize(path : String, @format : Format)
      @path = File.expand_path(path)
    end

    def read : Channel(ReadResult)
      result = Channel(ReadResult).new(1)
      spawn do
        result.send(read_snapshot)
      ensure
        result.close
      end
      result
    end

    private def read_snapshot : ReadResult
      content = File.read(@path)
      case @format
      in .legacy_tsv?
        LegacyTSV.decode(content, @path)
      in .json?
        JSONDocument.decode(content, @path)
      end
    rescue error : IO::Error
      ReadFailure.new(Diagnostic.new(DiagnosticCode::ReadFailed, @path, error.message || "Could not read inventory"))
    end
  end
end
