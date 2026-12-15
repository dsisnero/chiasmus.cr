module Porting
  # Normalizes language-native symbol names for port matching.
  module Naming
    extend self

    def normalized_key(name : String) : String
      segments(name).map { |segment| normalize_token(segment) }
        .reject(&.empty?)
        .join(".")
    end

    def normalized_simple(name : String) : String
      pieces = segments(name)
      return "" if pieces.empty?
      normalize_token(pieces.last)
    end

    def normalized_owner(name : String) : String
      pieces = segments(name)
      return "" if pieces.size < 2
      pieces[0...-1].map { |segment| normalize_token(segment) }
        .reject(&.empty?)
        .join(".")
    end

    def normalize_token(token : String) : String
      cleaned = token.gsub(/^@+/, "")
      cleaned = strip_generic_arguments(cleaned)
      cleaned = cleaned.gsub("+", "_plus_")
      cleaned = cleaned.gsub(/([A-Z]+)([A-Z][a-z])/, "\\1_\\2")
      cleaned = cleaned.gsub(/([a-z\d])([A-Z])/, "\\1_\\2")
      cleaned = cleaned.gsub(/[^A-Za-z0-9]+/, "_")
      cleaned = cleaned.downcase
      cleaned = cleaned.gsub(/(?:_escaped|escaped)\z/, "")
      cleaned.gsub(/^_+|_+$/, "").gsub(/_+/, "_")
    end

    # Crystal type and owner names carry generic arguments (`Select(T)`,
    # `Hash(K, V)`), while the corresponding source spelling is usually bare
    # (`Select`). Remove balanced type-argument lists before tokenizing so the
    # declaration name and its owner compare across languages.
    private def strip_generic_arguments(token : String) : String
      return token if token.includes?(' ')

      value = token
      loop do
        updated = value.gsub(/<[^<>]*>/, "").gsub(/\([^()]*\)/, "").gsub(/\[[^\[\]]*\]/, "")
        break if updated == value
        value = updated
      end
      value
    end

    private def segments(name : String) : Array(String)
      return [name] if name.includes?(' ')
      return name.split(/::|\./) if name.includes?("::") || name.includes?('.')
      [name]
    end
  end
end
