require "json"

module Porting
  # Structural JSON editing that preserves numeric tokens in unedited fields.
  # Crystal's pull parser retains these tokens even when they cannot round-trip
  # through a JSON::Any projection.
  module RawJSON
    def self.object(content : String) : Hash(String, String)
      parser = JSON::PullParser.new(content)
      fields = {} of String => String
      parser.read_object do |name|
        parser.raise("Duplicate JSON field #{name.inspect}") if fields.has_key?(name)
        fields[name] = parser.read_raw
      end
      parser.raise("Unexpected content after JSON object") unless parser.kind.eof?
      fields
    end

    def self.array(content : String) : Array(String)
      parser = JSON::PullParser.new(content)
      entries = [] of String
      parser.read_array { entries << parser.read_raw }
      parser.raise("Unexpected content after JSON array") unless parser.kind.eof?
      entries
    end

    def self.write_object(fields : Hash(String, String)) : String
      JSON.build do |json|
        json.object { fields.each { |name, raw| json.field(name) { json.raw(raw) } } }
      end
    end

    def self.write_array(entries : Enumerable(String)) : String
      JSON.build do |json|
        json.array { entries.each { |raw| json.raw(raw) } }
      end
    end
  end
end
