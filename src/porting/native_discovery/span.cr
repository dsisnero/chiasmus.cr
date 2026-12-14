require "tree_sitter"
require "../span"

# Native parser projection shared by graph and discovery callers.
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

  # The first error or missing node below `root`. Diagnostics that report a
  # recovered syntax error use this so the location names the construct the
  # parser rejected instead of the whole file.
  def self.from_error(root : TreeSitter::Node) : self
    from_node(first_error(root) || root)
  end

  private def self.first_error(node : TreeSitter::Node) : TreeSitter::Node?
    return node if node.error? || node.missing?
    (0...node.child_count.to_i).each do |index|
      if found = first_error(node.child(index))
        return found
      end
    end
    nil
  end
end
