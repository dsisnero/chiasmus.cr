module Porting::CLI
  # :nodoc:
  module ScopePaths
    def self.logical_relative(root : Path, path : Path) : String?
      relative = path.relative_to?(root)
      return unless relative

      logical = relative.to_posix(mappings: false).to_s
      return if logical == ".." || logical.starts_with?("../")

      logical
    end

    {% if flag?(:win32) %}
      def self.reparse_point?(path : String) : Bool
        attributes = LibC.GetFileAttributesW(path.check_no_null_byte.to_utf16)
        if attributes == LibC::INVALID_FILE_ATTRIBUTES
          raise File::Error.from_winerror("Checking native scope path attributes", file: path)
        end
        attributes.bits_set?(LibC::FILE_ATTRIBUTE_REPARSE_POINT)
      end
    {% end %}
  end
end
