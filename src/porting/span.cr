require "json"

module Porting
  # A source location with zero-based bytes and columns, one-based lines,
  # and exclusive end coordinates.
  record Span, start_byte : Int32, end_byte : Int32, start_line : Int32, start_column : Int32, end_line : Int32, end_column : Int32 do
    include JSON::Serializable

    # Line-oriented formats represent unavailable byte and column detail with zeroes.
    def self.line_range(start_line : Int, end_line : Int = start_line) : self
      new(0, 0, start_line.to_i32, 0, end_line.to_i32, 0)
    end

    def bytes : Range(Int32, Int32)
      start_byte...end_byte
    end
  end
end
