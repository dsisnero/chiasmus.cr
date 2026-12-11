require "json"
require "set"

module Porting::Verification
  # The logical source or target workspace used for input and argument paths.
  enum Root
    Source
    Target
  end

  # The declared role of each input in the verification snapshot.
  enum InputRole
    Source
    Target
    Test
    Configuration
  end

  # A collector selection can identify a case, a file or a full suite.
  enum Granularity
    Case
    File
    Suite
  end

  # Paths are logical, relative to the declared source or target root.
  record Input, root : Root, role : InputRole, path : String do
    include JSON::Serializable
  end

  # An exact runner selection ID, including any framework-defined grouping.
  record Selection, id : String, granularity : Granularity do
    include JSON::Serializable
  end

  # The configured version accompanies a fingerprint of the resolved executable.
  record Tool, executable : String, version : String do
    include JSON::Serializable
  end

  # An argument is either literal or a path resolved inside a staged root.
  record Argument, value : String, root : Root? = nil do
    include JSON::Serializable
  end

  private module Validation
    def self.invalid(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidVerification, message)
    end

    def self.text(value : String, label : String, *, allow_empty : Bool = false) : Nil
      if !value.valid_encoding? || value.includes?('\0') || (!allow_empty && value.blank?)
        invalid("Invalid #{label}")
      end
    end

    def self.absolute(value : String, label : String) : Nil
      text(value, label)
      invalid("Expected an absolute #{label}") unless Path[value].absolute?
    end

    def self.relative(value : String, label : String) : Nil
      text(value, label)
      return if value == "."

      if Path[value].absolute? || value.split('/').any?(&.in?("", ".", "..")) || value.includes?('\\')
        invalid("Expected a normalized relative #{label}")
      end
    end

    def self.unique(values : Enumerable(String), label : String) : Nil
      ids = Set(String).new
      values.each do |value|
        text(value, label)
        invalid("Repeated #{label} #{value.inspect}") unless ids.add?(value)
      end
    end

    def self.member(value : Enum, label : String) : Nil
      invalid("Invalid #{label}") unless value.class.values.includes?(value)
    end
  end

  # A trusted, explicitly configured runner command. Environment values are
  # public provenance and will appear in receipts. No host variables are inherited.
  class Check
    @environment : Hash(String, String)
    @argv : Array(Argument)
    @selections : Array(Selection)

    getter id : String
    getter tool : Tool
    getter working_root : Root
    getter working_path : String
    getter timeout : Time::Span
    getter output_limit : Int32

    def initialize(@id : String, @tool : Tool, argv : Enumerable(Argument), selections : Enumerable(Selection),
                   *, environment : Hash(String, String) = {} of String => String, @working_root : Root = Root::Target,
                   @working_path : String = ".", @timeout : Time::Span = 60.seconds, @output_limit : Int32 = 64 * 1024)
      @argv = argv.to_a.dup
      @selections = selections.to_a.dup
      @environment = environment.to_a.sort_by(&.first).to_h
      validate!
    end

    def argv : Array(Argument)
      @argv.dup
    end

    def selections : Array(Selection)
      @selections.dup
    end

    def environment : Hash(String, String)
      @environment.dup
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "id", @id
        json.field "tool", @tool
        json.field "argv", @argv
        json.field "selections", @selections
        json.field "environment", @environment
        json.field "working_root", @working_root
        json.field "working_path", @working_path
        json.field "timeout_nanoseconds", @timeout.total_nanoseconds.to_i64
        json.field "output_limit", @output_limit
        json.field "collection_protocol", Collection::VERSION
      end
    end

    private def validate! : Nil
      Validation.text(@id, "check ID")
      Validation.absolute(@tool.executable, "tool executable")
      Validation.text(@tool.version, "tool version")
      Validation.member(@working_root, "working root")
      Validation.relative(@working_path, "working path")
      if @timeout <= Time::Span.zero || @timeout > 1.day
        Validation.invalid("Expected a check timeout within one day")
      end
      unless @output_limit.in?(1..16 * 1024 * 1024)
        Validation.invalid("Expected an output limit between 1 byte and 16 MiB per stream")
      end
      Validation.invalid("Each check requires at least one test selection") if @selections.empty?
      Validation.unique(@selections.map(&.id), "selection ID")
      @selections.each { |selection| Validation.member(selection.granularity, "selection granularity") }
      @argv.each do |argument|
        if root = argument.root
          Validation.member(root, "argument root")
          Validation.relative(argument.value, "argument path")
        else
          Validation.text(argument.value, "argument", allow_empty: true)
        end
      end
      @environment.each do |name, value|
        unless name.matches?(/\A[A-Za-z_][A-Za-z_0-9]*\z/)
          Validation.invalid("Invalid environment name #{name.inspect}")
        end
        Validation.text(value, "environment value", allow_empty: true)
      end
    end
  end

  # Declare every file the checks depend on, including uncertain workspace
  # closures as directory inputs. Reading or constructing a profile is pure.
  class Profile
    DIGEST_VERSION = 1
    @inputs : Array(Input)
    @checks : Array(Check)

    getter id : String
    getter version : String
    getter source_root : String
    getter target_root : String
    getter sha256 : String

    def initialize(@id : String, @version : String, @source_root : String, @target_root : String,
                   inputs : Enumerable(Input), checks : Enumerable(Check))
      @inputs = inputs.to_a.sort_by { |input| {input.root.value, input.role.value, input.path} }
      @checks = checks.to_a.dup
      validate!
      @sha256 = Digest::SHA256.hexdigest(to_json)
    end

    def inputs : Array(Input)
      @inputs.dup
    end

    def root(root : Root) : String
      root.source? ? @source_root : @target_root
    end

    def check?(id : String) : Check?
      @checks.find { |check| check.id == id }
    end

    def select(check_ids : Enumerable(String)) : Array(Check)
      ids = check_ids.to_a
      Validation.invalid("At least one check must be explicitly selected") if ids.empty?
      Validation.unique(ids, "selected check ID")
      ids.map do |id|
        check?(id) || Validation.invalid("Unknown verification check #{id.inspect}")
      end
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "digest_version", DIGEST_VERSION
        json.field "id", @id
        json.field "version", @version
        json.field "source_root", @source_root
        json.field "target_root", @target_root
        json.field "inputs", @inputs
        json.field "checks", @checks
      end
    end

    private def validate! : Nil
      Validation.text(@id, "profile ID")
      Validation.text(@version, "profile version")
      Validation.absolute(@source_root, "source root")
      Validation.absolute(@target_root, "target root")
      Validation.invalid("Profile must declare at least one check") if @checks.empty?
      Validation.unique(@checks.map(&.id), "check ID")
      @inputs.each do |input|
        Validation.member(input.root, "input root")
        Validation.member(input.role, "input role")
        Validation.relative(input.path, "input path")
        if (input.role.source? && !input.root.source?) || (input.role.target? && !input.root.target?)
          Validation.invalid("Input role #{input.role} does not belong to #{input.root} root")
        end
      end
      if @inputs.uniq.size != @inputs.size
        Validation.invalid("Repeated input declaration")
      end
      {InputRole::Source, InputRole::Target, InputRole::Test}.each do |role|
        unless @inputs.any? { |input| input.role == role }
          Validation.invalid("Profile must declare a #{role} input")
        end
      end
    end
  end
end
