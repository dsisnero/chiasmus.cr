require "../discovery"
require "../identity"

module Porting
  module NativeDiscovery
    private alias Augmentation = Porting::Discovery
    private alias NativeAugmenter = Augmentation::Augmenter(TreeSitter::Node)

    # Runs native extraction and test providers while the caller owns the tree.
    class Coordinator
      @providers : Augmentation::Registry(TreeSitter::Node)

      def initialize(augmenters : Enumerable(NativeAugmenter), options : Hash(String, String))
        @providers = Augmentation::Registry(TreeSitter::Node).new(augmenters)
        @options = options.dup
      end

      def signature(language : String, extractor : LanguageExtractor?, *, configured : Bool = false) : String
        {
          extractor:    configured ? extractor.try(&.configured_cache_identity) : extractor.try(&.cache_identity),
          grammar:      extractor.try(&.grammar_language),
          augmentation: providers_for(extractor).signature(language, @options),
        }.to_json
      end

      def extract(
        root : TreeSitter::Node, source : String, file : String, language : String, extractor : LanguageExtractor?,
        *, discovery_path : String = file, configured_grammar : String? = nil,
      ) : Result
        diagnostics = [] of Augmentation::Diagnostic
        items = [] of Item
        if configured_grammar && !extractor
          return self.class.failed_result(file, language, "native_extractor_unavailable", "No native extractor for #{language}")
        end
        begin
          if extractor
            items = if configured_grammar
                      extractor.extract_with_tree_grammar(root, source, file, diagnostics)
                    else
                      extractor.extract_with_test_diagnostics(root, source, file, diagnostics)
                    end
          end
        rescue error
          diagnostics << Augmentation::Diagnostic.new("native_extraction_failed", error.message || error.class.name)
        end

        grammar = configured_grammar || extractor.try(&.grammar_language) || language
        context = Augmentation::Context(TreeSitter::Node).new(root, source, discovery_path, language, grammar, @options)
        providers = providers_for(extractor, items, diagnostics)
        report = Augmentation::Coordinator(TreeSitter::Node).new(providers).discover_tests(context)
        report = attach_source_diagnostics(report, extractor, diagnostics)
        report = report.with_file_path(file) unless discovery_path == file
        project_items(items, report, extractor)
      end

      private def attach_source_diagnostics(
        report : Augmentation::Report, extractor : LanguageExtractor?,
        diagnostics : Array(Augmentation::Diagnostic),
      ) : Augmentation::Report
        if provider = extractor.try(&.source_diagnostics_provider(diagnostics))
          status = if provider.status.partial? || report.status.ok? || report.status.partial?
                     Augmentation::Status::Partial
                   else
                     Augmentation::Status::Failed
                   end
          Augmentation::Report.new(report.file_path, report.language, status, report.providers + [provider])
        elsif !diagnostics.empty? && !extractor.try(&.supports_tests?)
          self.class.with_failure(report, diagnostics.first)
        else
          report
        end
      end

      def unparsed_test_report(language : String, file : String, items : Array(Item), force_parser : String?, extractor : LanguageExtractor?) : Augmentation::Report
        providers = unavailable_providers(language, force_parser, extractor)
        regex_supported = language.in?("typescript", "javascript", "tsx")
        if regex_supported
          descriptor = Augmentation::Descriptor.new("chiasmus.regex.#{language}", "1", language)
          candidates = items.compact_map { |item| Augmentation::Candidate.new(item.name) if item.kind == "test" }
          providers << Augmentation::ProviderResult.new(descriptor, Augmentation::Status::Ok, candidates, [] of Augmentation::Diagnostic)
        end

        status = unparsed_status(force_parser, regex_supported, providers)
        Augmentation::Report.new(file, language, status, providers.sort_by!(&.descriptor.id))
      end

      private def unavailable_providers(language : String, force_parser : String?, extractor : LanguageExtractor?) : Array(Augmentation::ProviderResult)
        descriptors = force_parser == "regex" ? @providers.capabilities(language) : providers_for(extractor).capabilities(language)
        diagnostic = if force_parser == "regex"
                       Augmentation::Diagnostic.new("native_provider_unavailable", "This provider requires a native parser")
                     else
                       Augmentation::Diagnostic.new("grammar_unavailable", "Grammar unavailable: #{extractor.try(&.grammar_language) || language}")
                     end
        if descriptors.empty? && force_parser != "regex"
          descriptors << Augmentation::Descriptor.new("chiasmus.discovery", "1", language)
        end
        status = force_parser == "regex" ? Augmentation::Status::Unsupported : Augmentation::Status::Failed
        descriptors.map { |descriptor| Augmentation::ProviderResult.new(descriptor, status, [] of Augmentation::Candidate, [diagnostic]) }
      end

      private def unparsed_status(force_parser : String?, regex_supported : Bool, providers : Array(Augmentation::ProviderResult)) : Augmentation::Status
        if force_parser == "regex"
          return Augmentation::Status::Unsupported unless regex_supported
          return providers.size == 1 ? Augmentation::Status::Ok : Augmentation::Status::Partial
        end
        force_parser.nil? && regex_supported ? Augmentation::Status::Partial : Augmentation::Status::Failed
      end

      def self.failed_result(file : String, language : String, code : String, message : String,
                             span : Span? = nil) : Result
        empty = Augmentation::Report.new(file, language, Augmentation::Status::Unsupported, [] of Augmentation::ProviderResult)
        report = with_failure(empty, Augmentation::Diagnostic.new(code, message, span))
        Result.new(items: [] of Item, parser_mode: "tree-sitter", test_reports: [report])
      end

      protected def self.with_failure(report : Augmentation::Report, diagnostic : Augmentation::Diagnostic) : Augmentation::Report
        status = report.status.ok? || report.status.partial? ? Augmentation::Status::Partial : Augmentation::Status::Failed
        descriptor = Augmentation::Descriptor.new("chiasmus.discovery", "1", report.language)
        failure = Augmentation::ProviderResult.new(descriptor, Augmentation::Status::Failed, [] of Augmentation::Candidate, [diagnostic])
        Augmentation::Report.new(report.file_path, report.language, status, report.providers + [failure])
      end

      private def providers_for(extractor : LanguageExtractor?, items = [] of Item, diagnostics = [] of Augmentation::Diagnostic) : Augmentation::Registry(TreeSitter::Node)
        return @providers unless extractor && extractor.supports_tests?

        @providers.with_provider(NativeTests.new(extractor.language, items, diagnostics))
      end

      private def project_items(items : Array(Item), report : Augmentation::Report, extractor : LanguageExtractor?) : Result
        native_id = extractor && extractor.supports_tests? ? NativeTests.id(extractor.language) : nil
        owners = {} of String => String
        native_collisions = [] of Augmentation::Diagnostic
        items = items.select do |item|
          if owner = owners[item.id]?
            native_collisions << collision(item.name, owner, owner) if native_id && item.kind == "test"
            next false
          end
          owners[item.id] = native_id || "native extractor"
          true
        end

        providers = report.providers.map do |provider|
          diagnostics = provider.diagnostics.dup
          if provider.descriptor.id == native_id
            diagnostics.concat(native_collisions)
          else
            add_augmented_items(provider, report.file_path, items, owners, diagnostics)
          end
          status = provider.status
          status = Augmentation::Status::Partial if diagnostics.size > provider.diagnostics.size && !status.failed?
          Augmentation::ProviderResult.new(provider.descriptor, status, provider.candidates, diagnostics)
        end

        status = providers.any?(&.status.partial?) ? Augmentation::Status::Partial : report.status
        Result.new(items: items, parser_mode: "tree-sitter", test_reports: [
          Augmentation::Report.new(report.file_path, report.language, status, providers),
        ])
      end

      private def add_augmented_items(
        provider : Augmentation::ProviderResult, path : String, items : Array(Item),
        owners : Hash(String, String), diagnostics : Array(Augmentation::Diagnostic),
      ) : Nil
        provider.candidates.each do |candidate|
          if candidate.name.empty? || candidate.name.each_char.any?(&.control?)
            diagnostics << Augmentation::Diagnostic.new("invalid_test_name", "Cannot project test name #{candidate.name.inspect} from #{provider.descriptor.id}", span: candidate.span)
            next
          end

          item = test_item(path, candidate)
          if owner = owners[item.id]?
            diagnostics << collision(candidate.name, provider.descriptor.id, owner, candidate.span)
          else
            owners[item.id] = provider.descriptor.id
            items << item
          end
        end
      end

      private def collision(name : String, provider : String, owner : String, span : Augmentation::Span? = nil) : Augmentation::Diagnostic
        Augmentation::Diagnostic.new("test_id_collision", "Duplicate test ID for #{name.inspect} from #{provider} and #{owner}", span: span)
      end

      private def test_item(file : String, candidate : Augmentation::Candidate) : Item
        id = Porting::Identity::LegacyID.from_parts(file, "test", candidate.name).value
        Item.new(id: id, kind: "test", scope: "test", name: candidate.name, file: file, span: candidate.span)
      end

      # Presents the tests already found by native extraction as a provider.
      private class NativeTests < NativeAugmenter
        getter descriptor : Augmentation::Descriptor

        def self.id(language : String) : String
          "chiasmus.native.#{language}"
        end

        def initialize(language : String, @items : Array(Item), @diagnostics : Array(Augmentation::Diagnostic))
          @descriptor = Augmentation::Descriptor.new(self.class.id(language), "1", language)
        end

        def discover(context : Augmentation::Context(TreeSitter::Node)) : Augmentation::AugmentationResult
          candidates = @items.compact_map do |item|
            next unless item.kind == "test"

            Augmentation::Candidate.new(item.name, item.span)
          end
          status = if @diagnostics.empty?
                     Augmentation::Status::Ok
                   elsif candidates.empty?
                     Augmentation::Status::Failed
                   else
                     Augmentation::Status::Partial
                   end
          Augmentation::AugmentationResult.new(status, candidates, @diagnostics)
        end
      end
    end
  end
end
