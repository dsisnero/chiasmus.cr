require "tree_sitter"
require "../../porting/span"

# Native parser projection for Chiasmus graph and discovery callers.
struct Porting::Span
  def self.from_node(node : TreeSitter::Node) : self
    start = node.start_point
    finish = node.end_point
    new(
      start_byte: node.start_byte.to_i32,
      end_byte: node.end_byte.to_i32,
      start_line: start.row.to_i + 1,
      start_column: start.column.to_i,
      end_line: finish.row.to_i + 1,
      end_column: finish.column.to_i,
    )
  end
end

module Chiasmus
  module Graph
    alias Span = ::Porting::Span
  end
end
