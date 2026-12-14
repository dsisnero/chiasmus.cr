require "digest/sha256"
require "set"
require "./span"

module Porting
  # Stable identity inputs for a declaration within one source language.
  # Location is carried separately by OccurrenceIdentityInput.
  record DeclarationIdentityInput,
    language : String,
    kind : String,
    name : String,
    namespace : String? = nil,
    owner_chain : Array(String) = [] of String,
    overload_key : String? = nil,
    disambiguator : String? = nil

  # Location-bearing identity for one syntax occurrence in a logical checkout.
  record OccurrenceIdentityInput,
    logical_relative_path : String,
    span : Span,
    ast_role : String

  # Versioned IDs local to a source universe.
  module DeclarationIdentity
    VERSION = "v1"

    # Builds a declaration key independent of checkout root and source span.
    def self.declaration_id(input : DeclarationIdentityInput) : String
      fields = [
        VERSION,
        normalize(input.language),
        normalize_optional(input.namespace),
        input.owner_chain.map { |owner| normalize(owner) },
        normalize(input.kind),
        normalize(input.name),
        normalize_optional(input.overload_key).try { |key| normalize_signature(key) },
        normalize_optional(input.disambiguator),
      ]
      "decl:v1:#{digest(fields)}"
    end

    # Builds an occurrence key that changes when path, span, or AST role moves.
    def self.occurrence_id(input : OccurrenceIdentityInput) : String
      fields = [
        VERSION,
        normalize_relative_path(input.logical_relative_path),
        input.span.start_byte,
        input.span.end_byte,
        input.span.start_line,
        input.span.start_column,
        input.span.end_line,
        input.span.end_column,
        normalize(input.ast_role),
      ]
      "occ:v1:#{digest(fields)}"
    end

    private def self.digest(fields) : String
      Digest::SHA256.hexdigest(fields.to_json)
    end

    private def self.normalize(value : String) : String
      value.strip
    end

    private def self.normalize_optional(value : String?) : String?
      value.try { |item| normalize(item) }
    end

    private def self.normalize_signature(value : String) : String
      value.split.join(' ')
    end

    private def self.normalize_relative_path(path : String) : String
      normalized = path.gsub('\\', '/').lchop("./")
      raise ArgumentError.new("occurrence path must be relative") if normalized.starts_with?('/')
      raise ArgumentError.new("occurrence path cannot traverse parents") if normalized.split('/').includes?("..")
      normalized
    end
  end

  # Legacy semantic inputs for the identity of one side of a reviewed port.
  record PortConceptIdentityInput, kind : String, name : String, signature : String? = nil

  # Stable v1 concept hashing for correspondences reviewed by the caller.
  module PortConceptIdentity
    VERSION = "port:v1"

    def self.semantic_key(input : PortConceptIdentityInput) : String
      {input.kind, input.name, input.signature}.to_json
    end

    def self.concept_id(source_language : String, source : PortConceptIdentityInput, target_language : String, target : PortConceptIdentityInput) : String
      fields = {VERSION, source_language, semantic_key(source), target_language, semantic_key(target)}
      "#{VERSION}:#{Digest::SHA256.hexdigest(fields.to_json)}"
    end
  end

  # External inventory references, compatibility scope, and reviewed aliases.
  module Identity
    # An exact external key. The historic component views are for callers that
    # previously interpreted part of the string for display or scoped lookup.
    record LegacyID, value : String do
      GENERIC_PARAMETERS = /<[^<>]*>/

      def self.from_parts(file : String, kind : String, name : String) : self
        new("#{file}::#{kind}::#{name}")
      end

      # Legacy Rust ledgers spell owners with their generic parameters, for
      # example `Generator<'a>.impl_fast_loop`, while declarations use the bare
      # owner. Matching should compare the declaration spelling.
      def self.normalize_name(name : String) : String
        normalized = name
        while normalized.matches?(GENERIC_PARAMETERS)
          normalized = normalized.gsub(GENERIC_PARAMETERS, "")
        end
        normalized
      end

      # Applies the historic first-two-separator convention. Callers that know
      # the original components should retain them separately.
      def legacy_parts? : Tuple(String, String, String)?
        parts = value.split("::", 3)
        return nil if parts.size < 3

        {parts[0], parts[1], parts[2]}
      end

      # The historic components with generic parameters removed from the name.
      def normalized_parts? : Tuple(String, String, String)?
        parts = legacy_parts?
        return nil unless parts

        {parts[0], parts[1], self.class.normalize_name(parts[2])}
      end

      def legacy_name : String
        value.split("::").last
      end

      def normalized_name : String
        self.class.normalize_name(legacy_name)
      end
    end

    # The path projection used for legacy plan and completion lookup.
    # Callers supply the vendor scope and any already expanded checkout root.
    class SourceScope
      @vendor_prefix : String?
      @repo_prefix : String?

      def initialize(vendor_src : String? = nil, expanded_root : String? = nil)
        vendor = vendor_src.try(&.strip)
        @vendor_prefix = normalize_file(vendor) if vendor && !vendor.empty?
        @repo_prefix = expanded_root.try { |root| normalize_separators(root).sub(%r{/$}, "") }
      end

      def canonical_id(source_id : String) : String
        if parts = LegacyID.new(source_id).legacy_parts?
          file, kind, name = parts
          LegacyID.from_parts(canonical_file(file), kind, name).value
        else
          source_id
        end
      end

      def canonical_file(file : String) : String
        normalized = normalize_file(file)
        return normalized unless vendor_prefix = @vendor_prefix

        if repo_prefix = @repo_prefix
          normalized = remove_prefix(normalized, repo_prefix)
        end
        suffix = remove_prefix(normalized, vendor_prefix)
        suffix.empty? ? normalized : suffix
      end

      private def normalize_file(path : String) : String
        normalize_separators(path).sub(%r{^\./}, "").sub(%r{/$}, "")
      end

      private def normalize_separators(path : String) : String
        path.gsub('\\', '/').gsub(%r{/+}, "/")
      end

      private def remove_prefix(path : String, prefix : String) : String
        return path unless path == prefix || path.starts_with?("#{prefix}/")

        path[prefix.size..].lchop("/")
      end
    end

    # A reviewed exact binding between external keys, with its review basis.
    record ReviewedAlias, legacy_id : String, target_id : String, provenance : String do
      include JSON::Serializable
    end

    # A read-only alias registry that resolves explicit chains to terminal keys.
    class AliasMap
      # Why an alias registry could not be built.
      enum InvalidReason
        BlankLegacyID
        BlankTargetID
        BlankProvenance
        DuplicateAlias
        ConflictingAlias
        Cycle
      end

      # A validation failure identifying the alias that caused it.
      class Invalid < ArgumentError
        getter reason : InvalidReason
        getter legacy_id : String

        def initialize(@reason : InvalidReason, @legacy_id : String)
          super("Invalid reviewed alias #{@legacy_id.inspect}: #{@reason}")
        end
      end

      def initialize(aliases : Enumerable(ReviewedAlias) = [] of ReviewedAlias)
        @aliases = [] of ReviewedAlias
        @resolved = {} of String => String
        targets = {} of String => String

        aliases.each do |entry|
          validate(entry, targets)
          targets[entry.legacy_id] = entry.target_id
          @aliases << entry
        end

        @aliases.each { |entry| resolve_chain(entry.legacy_id, targets) }
      end

      def aliases : Array(ReviewedAlias)
        @aliases.dup
      end

      # Returns the exact terminal string for a registered alias, if present.
      def resolve?(legacy_id : String) : String?
        @resolved[legacy_id]?
      end

      private def validate(entry : ReviewedAlias, targets : Hash(String, String)) : Nil
        legacy_id = entry.legacy_id
        raise Invalid.new(InvalidReason::BlankLegacyID, legacy_id) if legacy_id.blank?
        raise Invalid.new(InvalidReason::BlankTargetID, legacy_id) if entry.target_id.blank?
        raise Invalid.new(InvalidReason::BlankProvenance, legacy_id) if entry.provenance.blank?

        if target = targets[legacy_id]?
          reason = target == entry.target_id ? InvalidReason::DuplicateAlias : InvalidReason::ConflictingAlias
          raise Invalid.new(reason, legacy_id)
        end
      end

      private def resolve_chain(legacy_id : String, targets : Hash(String, String)) : Nil
        return if @resolved.has_key?(legacy_id)

        seen = Set(String).new
        current = legacy_id
        while (target = targets[current]?) && !@resolved.has_key?(current)
          raise Invalid.new(InvalidReason::Cycle, current) unless seen.add?(current)

          current = target
        end
        terminal = @resolved[current]? || current
        seen.each { |alias_id| @resolved[alias_id] = terminal }
      end
    end
  end
end
