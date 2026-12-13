require "./declarations"
require "../declaration_facts"
require "../reconciliation/port_concepts"

module Porting::TypedExtraction
  struct Declaration
    # Converts a callable with known parameters into a comparison surface.
    # The caller supplies the exact symbol ID used in its reconciliation input.
    def method_surface(symbol_id : String) : PortDom::MethodSurface?
      return unless kind.in?("method", "function", "constructor")
      return unless parameters = @parameters
      surface_parameters = parameters.map do |parameter|
        PortDom::Param.new(parameter.name, parameter.type_name.try { |name| PortDom::TypeRef.new(name) }, variadic: parameter.variadic?)
      end
      PortDom::MethodSurface.new(symbol_id, name, surface_parameters, return_type.try { |name| PortDom::TypeRef.new(name) })
    end
  end

  struct Result
    # Writes the per-file declarations in the hosted sidecar JSONL format.
    def write_jsonl(output : IO) : Nil
      to_json(output)
      output.puts
    end

    # Renders declaration facts only, using typed kinds and signatures.
    def declaration_facts : String
      lines = [] of String
      DeclarationFacts.append(lines, declarations, &.kind)
      lines.join("\n")
    end

    # Returns callable comparison surfaces with occurrence IDs, retaining overloads.
    def method_surfaces : Array(PortDom::MethodSurface)
      declarations.compact_map do |declaration|
        id = declaration.occurrence_id || declaration.declaration_id
        declaration.method_surface(id) if id
      end
    end
  end

  # Exact typed sidecar aliases for portable concept reconciliation.
  class TypedIndex < Reconciliation::PortConcepts::TypedIndex
    def self.load(path : String?, language : String) : self
      index = new
      return index unless path

      File.each_line(path) do |line|
        next if line.strip.empty?
        Result.from_json(line).declarations.each do |declaration|
          index.add(declaration) if language.empty? || declaration.language == language
        end
      end
      index
    end

    def add(declaration : Declaration) : Nil
      add(declaration.legacy_aliases, declaration.declaration_id)
    end
  end
end
