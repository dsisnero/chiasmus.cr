require "json"
require "set"

module Porting
  # Synchronous test augmentation over a parser-owned root.
  module Discovery
    # Augmentation surfaces implemented by the coordinator.
    enum Surface
      Tests
    end

    # Whether the requested capability ran and whether its findings are complete.
    enum Status
      Ok
      Partial
      Unsupported
      Failed
    end

    # Registered identity and version for one language and surface.
    record Descriptor, id : String, version : String, language : String, surface : Surface = Surface::Tests do
      include JSON::Serializable
    end

    # Byte offsets and columns are zero-based, end coordinates are exclusive,
    # and lines are one-based.
    record Span, start_byte : Int32, end_byte : Int32, start_line : Int32, start_column : Int32, end_line : Int32, end_column : Int32 do
      include JSON::Serializable
    end

    # One discovered occurrence. Adapters assign public IDs and logical paths.
    struct Candidate
      include JSON::Serializable

      getter name : String
      getter span : Span?
      getter owner : String?

      def initialize(@name : String, @span : Span? = nil, @owner : String? = nil, metadata : Hash(String, String) = {} of String => String)
        @metadata = metadata.dup
      end

      def metadata : Hash(String, String)
        @metadata.dup
      end
    end

    # A provider-reported limitation or error.
    record Diagnostic,
      code : String,
      message : String,
      span : Span? = nil,
      metadata : Hash(String, String) = {} of String => String do
      include JSON::Serializable

      def initialize(@code : String, @message : String, @span : Span? = nil, metadata : Hash(String, String) = {} of String => String)
        @metadata = metadata.dup
      end

      def metadata : Hash(String, String)
        @metadata.dup
      end
    end

    # Borrowed parse input. Providers inspect the root during the call and
    # return portable values. The caller owns the parser and tree lifetime.
    struct Context(T)
      getter root : T
      getter source : String
      getter file_path : String
      getter language : String
      getter grammar : String

      def initialize(@root : T, @source : String, @file_path : String, @language : String, @grammar : String, options : Hash(String, String) = {} of String => String)
        @options = options.dup
      end

      def options : Hash(String, String)
        @options.dup
      end
    end

    # Raw provider output. Registry identity is attached by the coordinator.
    record AugmentationResult, status : Status, candidates : Array(Candidate) = [] of Candidate, diagnostics : Array(Diagnostic) = [] of Diagnostic

    # A provider borrowed across file tasks. Implementations keep per-file
    # state in the context or local variables and inspect the root synchronously.
    abstract class Augmenter(T)
      abstract def descriptor : Descriptor
      abstract def discover(context : Context(T)) : AugmentationResult
    end

    # Findings and diagnostics attributed to the registered provider.
    record ProviderResult, descriptor : Descriptor, status : Status, candidates : Array(Candidate), diagnostics : Array(Diagnostic) do
      include JSON::Serializable
    end

    # Aggregate status with ordered, independently attributable provider results.
    # An entirely supported run is Ok. A mix of complete or partial findings
    # and any limitations is Partial. An unsuccessful run is Failed if any
    # provider failed, and Unsupported if no provider could run.
    record Report, file_path : String, language : String, status : Status, providers : Array(ProviderResult) do
      include JSON::Serializable

      # Projects the same findings onto an adapter-resolved logical path.
      def with_file_path(file_path : String) : Report
        Report.new(file_path, @language, @status, @providers.dup)
      end

      def candidates : Array(Candidate)
        @providers.flat_map(&.candidates)
      end

      def diagnostics : Array(Diagnostic)
        @providers.flat_map(&.diagnostics)
      end
    end

    # Immutable membership and descriptors, ordered by provider ID.
    class Registry(T)
      @entries : Array(Tuple(Descriptor, Augmenter(T)))

      def initialize(providers : Enumerable(Augmenter(T)))
        ids = Set(String).new
        @entries = [] of Tuple(Descriptor, Augmenter(T))
        providers.each do |provider|
          descriptor = validated_descriptor(provider)
          raise ArgumentError.new("Duplicate discovery provider ID: #{descriptor.id}") unless ids.add?(descriptor.id)
          @entries << {descriptor, provider}
        end
        @entries.sort_by!(&.first.id)
      end

      # Adds a provider while preserving the registered descriptors of existing providers.
      def with_provider(provider : Augmenter(T)) : Registry(T)
        descriptor = validated_descriptor(provider)
        if @entries.any? { |entry| entry.first.id == descriptor.id }
          raise ArgumentError.new("Duplicate discovery provider ID: #{descriptor.id}")
        end
        entries = @entries.dup
        entries << {descriptor, provider}
        Registry(T).new(entries.sort_by!(&.first.id))
      end

      protected def initialize(@entries : Array(Tuple(Descriptor, Augmenter(T))))
      end

      # Lists registered test providers of a language without invoking them.
      def capabilities(language : String) : Array(Descriptor)
        for_tests(language).map(&.first)
      end

      # Canonical cache input for the providers and resolved options of a language.
      def signature(language : String, options : Hash(String, String) = {} of String => String) : String
        {language: language, options: options.to_a.sort_by!(&.first).to_h, providers: capabilities(language)}.to_json
      end

      private def validated_descriptor(provider : Augmenter(T)) : Descriptor
        descriptor = provider.descriptor
        raise ArgumentError.new("Blank discovery provider id") if descriptor.id.blank?
        raise ArgumentError.new("Blank discovery provider version") if descriptor.version.blank?
        raise ArgumentError.new("Blank discovery provider language") if descriptor.language.blank?
        descriptor
      end

      protected def for_tests(language : String) : Array(Tuple(Descriptor, Augmenter(T)))
        @entries.select do |descriptor, _provider|
          descriptor.language == language && descriptor.surface.tests?
        end
      end
    end

    # Runs eligible providers in the file task while the borrowed tree is live.
    class Coordinator(T)
      def initialize(@registry : Registry(T))
      end

      def discover_tests(context : Context(T)) : Report
        providers = @registry.for_tests(context.language).map do |descriptor, provider|
          discover(context, descriptor, provider)
        end
        Report.new(context.file_path, context.language, status_for(providers), providers)
      end

      private def discover(context : Context(T), descriptor : Descriptor, provider : Augmenter(T)) : ProviderResult
        result = provider.discover(context)
        ProviderResult.new(descriptor, result.status, result.candidates.dup, result.diagnostics.dup)
      rescue exception
        diagnostic = Diagnostic.new("provider_exception", exception.message || exception.class.name)
        ProviderResult.new(descriptor, Status::Failed, [] of Candidate, [diagnostic])
      end

      private def status_for(providers : Array(ProviderResult)) : Status
        statuses = providers.map(&.status).to_set
        return Status::Unsupported if statuses.empty? || statuses == Set{Status::Unsupported}
        return Status::Ok if statuses == Set{Status::Ok}
        return Status::Partial if statuses.includes?(Status::Ok) || statuses.includes?(Status::Partial)
        Status::Failed
      end
    end
  end
end
