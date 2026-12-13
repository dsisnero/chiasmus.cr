require "../../porting"

module Porting::CLI
  VERSION = 1

  class CommandError < Exception
    getter code : String
    getter status : Int32
    getter details : JSON::Any?

    def initialize(@code : String, message : String, @status : Int32 = 1, @details : JSON::Any? = nil)
      super(message)
    end
  end

  def self.invalid(message : String) : NoReturn
    raise CommandError.new("invalid_configuration", message, 2)
  end

  def self.strict_object(value : JSON::Any?, label : String, allowed : Enumerable(String)) : Hash(String, JSON::Any)
    fields = value.try(&.as_h?) || invalid("Expected #{label} to be an object")
    unknown = fields.keys.reject { |key| allowed.includes?(key) }
    invalid("Unknown #{label} fields: #{unknown.sort!.join(", ")}") unless unknown.empty?
    fields
  end

  def self.required_string(fields : Hash(String, JSON::Any), key : String) : String
    value = fields[key]?.try(&.as_s?)
    invalid("Expected a nonblank #{key} string") if value.nil? || value.blank? || value.includes?('\0')
    value
  end

  def self.versioned_json(content : String, label : String) : JSON::Any
    invalid("Expected UTF-8 #{label}") unless content.valid_encoding?
    parser = JSON::PullParser.new(content)
    check_duplicate_fields(parser)
    parser.raise("Unexpected trailing content") unless parser.kind.eof?
    value = JSON.parse(content)
    unless value.as_h? && value["version"]?.try(&.as_i64?) == VERSION
      invalid("Expected #{label} version #{VERSION}")
    end
    value
  rescue error : JSON::Error
    invalid("Invalid #{label}: #{error.message}")
  end

  private def self.check_duplicate_fields(parser : JSON::PullParser) : Nil
    case parser.kind
    when .begin_object?
      keys = Set(String).new
      parser.read_object do |key|
        parser.raise("Duplicate JSON field #{key.inspect}") unless keys.add?(key)
        check_duplicate_fields(parser)
      end
    when .begin_array?
      parser.read_array { check_duplicate_fields(parser) }
    else
      parser.skip
    end
  end

  record InventoryConfig, format : String, path : String

  # Paths declared in this document are interpreted from its own directory.
  class Configuration
    getter source_root : String
    getter target_root : String
    getter fingerprint : String
    getter inventory : InventoryConfig?
    getter native : NativeConfig?
    @workflow : JSON::Any?

    def self.load(path : String) : self
      absolute = File.expand_path(path)
      new(File.read(absolute), File.dirname(absolute))
    rescue error : IO::Error
      raise CommandError.new("configuration_read_failed", error.message || "Could not read configuration", 2)
    end

    private def initialize(content : String, @directory : String)
      fields = CLI.strict_object(CLI.versioned_json(content, "project configuration"), "project configuration",
        {"version", "source_root", "target_root", "inventory", "native", "workflow"})
      @fingerprint = Digest::SHA256.hexdigest(content)
      @source_root = resolve(CLI.required_string(fields, "source_root"))
      @target_root = resolve(CLI.required_string(fields, "target_root"))
      if inventory = fields["inventory"]?
        selection = CLI.strict_object(inventory, "inventory selection", {"format", "path"})
        format = CLI.required_string(selection, "format")
        CLI.invalid("Unknown inventory format #{format.inspect}") unless format.in?("legacy_tsv", "json", "sqlite")
        @inventory = InventoryConfig.new(format, resolve(CLI.required_string(selection, "path")))
      end
      if native = fields["native"]?
        @native = NativeConfig.new(native, self)
      end
      if workflow = fields["workflow"]?
        CLI.strict_object(workflow, "workflow", {"verification", "policies", "refresh", "planning"})
        @workflow = workflow
      end
    end

    def resolve(path : String) : String
      CLI.invalid("Expected a nonblank path") if path.blank? || path.includes?('\0')
      File.expand_path(path, @directory)
    end

    def workflow : JSON::Any?
      @workflow.try(&.clone)
    end
  end
end

require "./native_config"
