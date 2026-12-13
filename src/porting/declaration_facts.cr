require "./span"

module Porting
  # Serializes declaration rows in the same order as hosted facts.
  module DeclarationFacts
    extend self

    def escape_atom(value : String) : String
      return value if value.matches?(/^[a-z][a-z0-9_]*$/)

      "'#{value.gsub("'", "''")}'"
    end

    # Emits definitions, qualified names, and signatures without graph relations.
    def append(lines : Array(String), definitions : Enumerable(T), &kind : T -> String) : Nil forall T
      definitions.each do |definition|
        span = definition.span
        lines << "defines(#{escape_atom(definition.file)}, #{escape_atom(definition.name)}, #{escape_atom(kind.call(definition))}, #{span.start_line}, #{span.end_line})."
      end
      definitions.each do |definition|
        next unless qualified_name = definition.qualified_name
        lines << "qualified_name(#{escape_atom(definition.file)}, #{escape_atom(definition.name)}, #{escape_atom(qualified_name)})."
      end
      definitions.each do |definition|
        next unless signature = definition.signature
        lines << "signature(#{escape_atom(definition.file)}, #{escape_atom(definition.name)}, #{escape_atom(signature)})."
      end
    end
  end
end
