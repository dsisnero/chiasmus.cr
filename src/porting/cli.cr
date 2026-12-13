require "./cli/configuration"
require "./cli/inventory_read"
require "./cli/workflow"

{% if flag?(:porting_native) %}
  require "./cli/native"
{% end %}
{% if flag?(:porting_process) %}
  require "./verification/process"
{% end %}

module Porting::CLI
  private DEFAULT_PROGRAM_NAME = "chiasmus-porting"

  COMMANDS = %w(discover typed inventory initialize verify check update complete refresh migrate reconcile plan)
  USAGE    = <<-TEXT
    Usage: #{DEFAULT_PROGRAM_NAME} capabilities
           #{DEFAULT_PROGRAM_NAME} <command> --config PATH [--request PATH]

    Commands: #{COMMANDS.join(", ")}
    TEXT

  def self.run(args : Array(String), output : IO = STDOUT, error : IO = STDERR, *, program_name : String = DEFAULT_PROGRAM_NAME) : Int32
    command = args.first?
    if command.in?("--help", "-h") && args.size == 1
      output.puts usage(program_name)
      return 0
    end
    if command == "capabilities" && args.size == 1
      output.puts({version: VERSION, command: command, result: capabilities}.to_json)
      return 0
    end
    run_project(command, args.skip(1), output, program_name)
    0
  rescue ex : CommandError
    emit_error(error, command, ex.code, ex.message, ex.details)
    ex.status
  rescue ex : ProjectError
    issue = ex.failure
    details = issue.current_revision.try { |revision| JSON.parse({current_revision: revision}.to_json) }
    emit_error(error, command, issue.code.to_s.underscore, issue.message, details)
    1
  rescue ex : Inventory::Invalid
    emit_error(error, command, ex.diagnostic.code.to_s.underscore, ex.message)
    1
  rescue ex : IO::Error
    emit_error(error, command, "io_error", ex.message)
    1
  rescue ex : JSON::Error | ArgumentError
    emit_error(error, command, "invalid_input", ex.message)
    2
  end

  private def self.usage(program_name : String) : String
    return USAGE if program_name == DEFAULT_PROGRAM_NAME

    USAGE.gsub(DEFAULT_PROGRAM_NAME) { program_name }
  end

  private def self.run_project(command : String?, arguments : Array(String), output : IO, program_name : String) : Nil
    unless command && COMMANDS.includes?(command)
      raise CommandError.new("usage_error", usage(program_name), 2)
    end

    options = options(arguments)
    config_path = options["--config"]? || raise CommandError.new("usage_error", "Expected --config PATH", 2)
    config = Configuration.load(config_path)
    request = options["--request"]?.try { |path| versioned_json(File.read(path), "request") }
    result = execute(command, config, request)
    output.puts({version: VERSION, command: command, config_sha256: config.fingerprint, result: result}.to_json)
  end

  private def self.options(args : Array(String)) : Hash(String, String)
    result = {} of String => String
    args.each_slice(2) do |pair|
      option = pair[0]
      if !option.in?("--config", "--request") || pair.size != 2 || result.has_key?(option)
        raise CommandError.new("usage_error", "Expected one value for each of --config and optional --request", 2)
      end
      value = pair[1]
      if value.blank? || value.starts_with?("--")
        raise CommandError.new("usage_error", "Expected a path after #{option}", 2)
      end
      result[option] = value
    end
    result
  end

  private def self.execute(command : String, config : Configuration, request : JSON::Any?) : JSON::Any
    case command
    when "inventory"
      InventoryRead.run(config, request)
    when "discover", "typed"
      {% if flag?(:porting_native) %}
        Native.run(command, config, request)
      {% else %}
        raise CommandError.new("capability_unavailable", "Configured discovery requires -Dporting_native", 3)
      {% end %}
    else
      Workflow.run(command, config, request)
    end
  end

  private def self.capabilities
    native = {{ flag?(:porting_native) }}
    sqlite = {{ flag?(:porting_sqlite) }}
    process_backend = {{ flag?(:porting_process) }}
    process_verification = {% if flag?(:porting_process) %} Verification::ProcessRunner.supported? {% else %} false {% end %}
    commands = %w(inventory refresh reconcile plan)
    commands << "discover" if native
    commands << "typed" if native && sqlite
    commands.concat(%w(initialize update migrate)) if sqlite
    commands.concat(%w(verify check complete)) if process_verification && sqlite
    {
      protocol_version: VERSION, capability: "porting.cli-v1", commands: commands.sort!,
      native_discovery: native, typed_extraction: native && sqlite, process_backend: process_backend,
      process_verification: process_verification, sqlite: sqlite,
    }
  end

  private def self.emit_error(output : IO, command : String?, code : String, message : String?, details : JSON::Any? = nil) : Nil
    output.puts({version: VERSION, command: command, error: {code: code, message: message, details: details}}.to_json)
  end
end
