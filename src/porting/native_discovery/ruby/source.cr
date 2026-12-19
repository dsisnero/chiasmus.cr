module Porting::NativeDiscovery
  # Ruby string/heredoc decoding can remove indentation and change byte counts.
  # Each resulting byte retains the physical source interval that produced it.
  private class RubySource
    getter text : String

    def initialize(@text : String, @parent : RubySource? = nil, @offsets : Array(Tuple(Int32, Int32))? = nil, @anchor : Int32 = 0)
    end

    def physical_range(start : Int32, finish : Int32) : Tuple(Int32, Int32)
      parent = @parent
      offsets = @offsets
      return {start, finish} unless parent && offsets

      first = offsets[start]?.try(&.first) || offsets.last?.try(&.last) || @anchor
      last = finish > start ? offsets[finish - 1]?.try(&.last) || first : first
      parent.physical_range(first, last)
    end

    class Builder
      getter size : Int32 = 0

      def initialize(@source : RubySource, @anchor : Int32)
        @text = IO::Memory.new
        @offsets = [] of Tuple(Int32, Int32)
      end

      def append(start : Int32, finish : Int32) : Nil
        @text.write(@source.text.to_slice[start...finish])
        (start...finish).each { |offset| @offsets << {offset, offset + 1} }
        @size += finish - start
      end

      def replace(start : Int32, finish : Int32, replacement : String) : Nil
        @text << replacement
        replacement.bytesize.times { @offsets << {start, finish} }
        @size += replacement.bytesize
      end

      def build : RubySource
        RubySource.new(@text.to_s, @source, @offsets, @anchor)
      end
    end
  end

  private class RubyEvalLiteral
    record Edit, start : Int32, finish : Int32, text : String, interpolation : TreeSitter::Node? = nil
    record Replacement, start : Int32, finish : Int32, original : TreeSitter::Node
    record Decoded, source : RubySource, interpolations : Array(Replacement)

    def initialize(@source : RubySource, @heredocs : Hash(UInt32, TreeSitter::Node))
    end

    private alias Resolver = Proc(TreeSitter::Node, String, String, String?)
    private alias Body = Tuple(TreeSitter::Node, Int32, Int32, Bool, Array(Edit))

    def decode(node : TreeSitter::Node, &resolver : Resolver) : Decoded?
      builder = RubySource::Builder.new(@source, node.start_byte.to_i)
      interpolations = [] of Replacement
      return unless decode_into?(node, builder, interpolations, resolver)

      Decoded.new(builder.build, interpolations)
    end

    private def decode_into?(
      node : TreeSitter::Node, builder : RubySource::Builder, interpolations : Array(Replacement),
      resolver : Resolver,
    ) : Bool
      case node.type
      when "chained_string"
        return node.named_children.all? { |child| decode_into?(child, builder, interpolations, resolver) }
      when "parenthesized_statements"
        if node.named_child_count == 1 && (child = node.named_child(0))
          return decode_into?(child, builder, interpolations, resolver)
        end
      when "string"
        return append_literal?(string_body(node), builder, interpolations, resolver)
      when "heredoc_beginning"
        if body = heredoc_body(node)
          return append_literal?(body, builder, interpolations, resolver)
        end
      end

      resolver.call(node, "ruby_eval_dynamic_source", "Ruby eval source must be a supported literal string or heredoc")
      false
    end

    private def append_literal?(body : Body, builder : RubySource::Builder, interpolations : Array(Replacement), resolver : Resolver) : Bool
      literal, start, finish, raw, edits = body
      literal.each_named_child do |child|
        next unless child.start_byte >= start && child.end_byte <= finish

        case child.type
        when "interpolation"
          replacement = resolver.call(child, "ruby_eval_interpolation", "Ruby eval interpolation is outside the supported static symbol call pattern")
          return false unless replacement

          edits << Edit.new(child.start_byte.to_i, child.end_byte.to_i, replacement, child)
        when "escape_sequence"
          next if raw
          replacement = decode_escape(child.text(@source.text))
          unless replacement
            resolver.call(child, "ruby_eval_escape", "Ruby eval string uses an unsupported escape sequence")
            return false
          end
          edits << Edit.new(child.start_byte.to_i, child.end_byte.to_i, replacement)
        end
      end
      append_edited(builder, interpolations, start, finish, edits)
      true
    end

    private def string_body(node : TreeSitter::Node) : Body
      opening = node.child(0)
      closing = node.child(node.child_count.to_i - 1)
      start = opening.end_byte.to_i
      finish = closing.start_byte.to_i
      delimiter = opening.text(@source.text)
      raw = delimiter == "'" || delimiter.starts_with?("%q")
      edits = raw ? single_quote_edits(start, finish, delimiter, closing.text(@source.text)) : [] of Edit
      {node, start, finish, raw, edits}
    end

    private def heredoc_body(node : TreeSitter::Node) : Body?
      body = @heredocs[node.start_byte]?
      return unless body && (ending = body.named_children.find(&.type.==("heredoc_end")))
      marker = node.text(@source.text).lchop("<<")
      delimiter = marker.lchop("~").lchop("-")
      return unless heredoc_delimiter(delimiter) == ending.text(@source.text)

      # The AST includes the opener's trailing newline and terminator indentation
      # in the body span. Neither belongs to the Ruby string value.
      first_newline = @source.text.byte_index('\n', body.start_byte.to_i)
      return unless first_newline
      start = first_newline + 1
      finish = ending.start_byte.to_i
      while finish > start && @source.text.to_slice[finish - 1].in?(32_u8, 9_u8)
        finish -= 1
      end
      return if finish < start

      raw = delimiter.starts_with?('\'')
      edits = marker.starts_with?('~') ? dedent_edits(start, finish) : [] of Edit
      {body, start, finish, raw, edits}
    end

    private def heredoc_delimiter(delimiter : String) : String?
      case delimiter[0]?
      when '`'       then nil
      when '\'', '"' then delimiter[1...-1]
      else                delimiter
      end
    end

    private def append_edited(
      builder : RubySource::Builder, interpolations : Array(Replacement),
      start : Int32, finish : Int32, edits : Array(Edit),
    ) : Nil
      cursor = start
      edits.sort_by! { |edit| {edit.start, -edit.finish} }.each do |edit|
        # An interpolation can cover indentation bytes on its internal lines.
        next if edit.finish <= cursor

        builder.append(cursor, edit.start)
        begin_replacement = builder.size
        builder.replace(edit.start, edit.finish, edit.text)
        if original = edit.interpolation
          interpolations << Replacement.new(begin_replacement, builder.size, original)
        end
        cursor = edit.finish
      end
      builder.append(cursor, finish)
    end

    private def single_quote_edits(start : Int32, finish : Int32, opening : String, closing : String) : Array(Edit)
      # Single-quoted Ruby strings only unescape backslash and delimiters.
      edits = [] of Edit
      bytes = @source.text.to_slice
      cursor = start
      while cursor + 1 < finish
        following = bytes[cursor + 1]
        if bytes[cursor] == 92 && following.in?(92_u8, opening.to_slice.last, closing.to_slice.first)
          edits << Edit.new(cursor, cursor + 2, following.chr.to_s)
          cursor += 2
        else
          cursor += 1
        end
      end
      edits
    end

    private def dedent_edits(start : Int32, finish : Int32) : Array(Edit)
      bytes = @source.text.to_slice
      lines = [] of Tuple(Int32, Int32)
      indentation = Int32::MAX
      line = start
      while line < finish
        cursor, width = indent_from(line, finish)
        lines << {line, cursor}
        if cursor < finish && !bytes[cursor].in?(10_u8, 13_u8)
          indentation = Math.min(indentation, width)
        end
        line = (@source.text.byte_index('\n', cursor) || finish) + 1
      end
      return [] of Edit if indentation.zero? || indentation == Int32::MAX

      lines.compact_map do |(line_start, indent_end)|
        cursor, _ = indent_from(line_start, indent_end, limit: indentation)
        Edit.new(line_start, cursor, "") if cursor > line_start
      end
    end

    private def indent_from(start : Int32, finish : Int32, *, limit : Int32 = Int32::MAX) : Tuple(Int32, Int32)
      bytes = @source.text.to_slice
      cursor = start
      width = 0
      while cursor < finish && bytes[cursor].in?(32_u8, 9_u8)
        next_width = bytes[cursor] == 9 ? (width // 8 + 1) * 8 : width + 1
        break if next_width > limit
        width = next_width
        cursor += 1
      end
      {cursor, width}
    end

    private SIMPLE_ESCAPES = {
      "a" => "\a", "b" => "\b", "e" => "\e", "f" => "\f", "n" => "\n",
      "r" => "\r", "s" => " ", "t" => "\t", "v" => "\v", "\n" => "", "\r\n" => "",
    }

    private def decode_escape(escape : String) : String?
      spelling = escape.byte_slice(1)
      if value = SIMPLE_ESCAPES[spelling]?
        return value
      end

      case spelling
      when /\Ax([0-9a-fA-F]{1,2})\z/ then byte_string($1.to_i(16))
      when /\A([0-7]{1,3})\z/        then byte_string($1.to_i(8) % 256)
      when /\Au([0-9a-fA-F]{4})\z/   then unicode_character($1)
      when /\Au\{([0-9a-fA-F ]+)\}\z/
        characters = $1.split.map { |hex| unicode_character(hex) }
        characters.join if characters.none?(Nil)
      when "c", "C", "M"
        nil
      else
        spelling
      end
    end

    private def byte_string(value : Int32) : String
      String.new(Bytes[value.to_u8])
    end

    private def unicode_character(hex : String) : String?
      value = hex.to_i?(16)
      value.chr.to_s if value && (0..0x10ffff).includes?(value) && !(0xd800..0xdfff).includes?(value)
    end
  end
end
