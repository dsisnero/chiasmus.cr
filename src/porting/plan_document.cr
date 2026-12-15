require "digest/sha256"
require "json"
require "./project"

module Porting::PlanDocument
  VERSION    =      1
  MAX_FOCUS  =    500
  MAX_TEXT   =    240
  MAX_ITEMS  =     30
  MAX_LINES  =    200
  MAX_BYTES  = 16_000
  ITEM_ID_RE = /\Aitem-([1-9][0-9]*)\z/

  record Item, id : String, row_id : String? = nil, text : String = "" do
    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "id", id
        json.field "row_id", row_id
        json.field "text", text
      end
    end
  end

  struct State
    getter revision : Revision
    getter focus : String
    @items : Array(Item)

    def initialize(@revision : Revision, @focus : String, items : Array(Item))
      @items = items.dup
    end

    def items : Array(Item)
      @items.dup
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "revision", revision
        json.field "focus", focus
        json.field "items", items
      end
    end
  end

  # Committed review export shape for a fresh clone.
  struct Export
    getter version : Int32
    getter revision : Int64
    getter focus : String
    @items : Array(Item)

    def initialize(@revision : Int64, @focus : String, items : Array(Item), @version : Int32 = VERSION)
      @items = items.dup
    end

    def items : Array(Item)
      @items.dup
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "version", version
        json.field "revision", revision
        json.field "focus", focus
        json.field "items", items
      end
    end

    def self.decode(content : String) : Outcome(self)
      reject("Expected UTF-8 plan export") unless content.valid_encoding?
      fields = RawJSON.object(content)
      reject("Expected plan export fields version, revision, focus, items") unless fields.keys.sort! == %w[focus items revision version]
      version = read_int(JSON.parse(fields["version"]), "version")
      reject("Unsupported plan export version #{version}") unless version == VERSION
      revision = read_int(JSON.parse(fields["revision"]), "revision")
      reject("Expected a nonnegative plan revision") if revision < 0
      focus = string(JSON.parse(fields["focus"]), "focus")
      items = RawJSON.array(fields["items"]).map_with_index do |raw, index|
        decode_item(raw, "items[#{index}]")
      end
      export = new(revision, focus, items)
      Patch.validate_state!(State.new(Revision.new("export", revision), focus, items))
      Outcome(self).new(export)
    rescue error : ProjectError
      Outcome(self).new(error.failure)
    rescue error : JSON::ParseException
      Outcome(self).new(Failure.new(FailureCode::InvalidSeed, error.message || "Malformed plan export JSON"))
    end

    private def self.decode_item(raw : String, label : String) : Item
      fields = RawJSON.object(raw)
      reject("#{label} must contain id, row_id and text") unless fields.keys.sort! == %w[id row_id text]
      id = string(JSON.parse(fields["id"]), "#{label}.id")
      reject("#{label}.id must be nonblank") if id.blank?
      row_value = JSON.parse(fields["row_id"])
      row_id = row_value.raw.nil? ? nil : (row_value.as_s? || reject("#{label}.row_id must be a string or null"))
      text = string(JSON.parse(fields["text"]), "#{label}.text")
      Item.new(id, row_id, text)
    end

    private def self.reject(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidSeed, message)
    end

    private def self.read_int(value : JSON::Any, label : String) : Int64
      value.as_i64? || reject("Expected an integer #{label}")
    end

    private def self.string(value : JSON::Any, label : String) : String
      value.as_s? || reject("Expected a string #{label}")
    end
  end

  struct AddItem
    getter row_id : String?
    getter text : String
    getter position : Int64?

    def initialize(@row_id : String?, @text : String, @position : Int64?)
    end
  end

  struct UpdateItem
    alias Value = String | Nil | Omitted

    getter id : String
    getter row_id : Value
    getter text : Value

    def initialize(@id : String, @row_id : Value = Omitted.new, @text : Value = Omitted.new)
    end
  end

  class Patch
    private FIELDS        = {"focus", "add", "update", "remove", "order"}
    private ADD_FIELDS    = {"row_id", "text", "position"}
    private UPDATE_FIELDS = {"id", "row_id", "text"}

    getter focus : String?
    @add : Array(AddItem)
    @update : Array(UpdateItem)
    @remove : Array(String)
    @order : Array(String)?

    def initialize(@focus : String? = nil, add : Array(AddItem) = [] of AddItem,
                   update : Array(UpdateItem) = [] of UpdateItem, remove : Array(String) = [] of String,
                   @order : Array(String)? = nil)
      @add = add.dup
      @update = update.dup
      @remove = remove.dup
      @order = @order.try(&.dup)
    end

    def add : Array(AddItem)
      @add.dup
    end

    def update : Array(UpdateItem)
      @update.dup
    end

    def remove : Array(String)
      @remove.dup
    end

    def order : Array(String)?
      @order.try(&.dup)
    end

    def self.decode(content : String) : Outcome(self)
      reject("Expected UTF-8 plan patch") unless content.valid_encoding?
      fields = RawJSON.object(content)
      fields.each_key { |name| reject("Unknown plan patch field #{name.inspect}") unless FIELDS.includes?(name) }
      patch = new(
        focus: fields["focus"]?.try { |raw| read_string(JSON.parse(raw), "focus") },
        add: read_add(fields["add"]?),
        update: read_update(fields["update"]?),
        remove: read_remove(fields["remove"]?),
        order: fields["order"]?.try { |raw| read_string_array(JSON.parse(raw), "order") },
      )
      patch.validate!
      Outcome(self).new(patch)
    rescue error : ProjectError
      Outcome(self).new(error.failure)
    rescue error : JSON::ParseException
      Outcome(self).new(Failure.new(FailureCode::InvalidPatch, error.message || "Malformed plan patch JSON"))
    end

    def validate! : Nil
      if @focus.nil? && @add.empty? && @update.empty? && @remove.empty? && @order.nil?
        reject("At least one plan patch field is required")
      end
      @focus.try { |focus| validate_text!(focus, "focus", MAX_FOCUS, allow_empty: true) }
      validate_add!
      validate_update!
      @remove.each_with_index do |id, index|
        reject("remove[#{index}] must be nonblank") if id.blank?
      end
      @order.try do |order|
        reject("order must not contain blank ids") if order.any?(&.blank?)
      end
    end

    private def validate_add! : Nil
      @add.each_with_index do |item, index|
        validate_optional_text!(item.text, "add[#{index}].text")
        validate_optional_text!(item.row_id, "add[#{index}].row_id")
        reject("add[#{index}] requires row_id or text") if blank_text?(item.row_id) && item.text.blank?
        if position = item.position
          reject("add[#{index}].position must be positive") unless position > 0
        end
      end
    end

    private def validate_update! : Nil
      @update.each_with_index do |item, index|
        reject("update[#{index}].id must be nonblank") if item.id.blank?
        reject("update[#{index}] requires row_id or text") if item.row_id.is_a?(Omitted) && item.text.is_a?(Omitted)
        validate_optional_value(item.row_id, "update[#{index}].row_id")
        validate_optional_value(item.text, "update[#{index}].text")
      end
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        if focus = @focus
          json.field "focus", focus
        end
        unless @add.empty?
          json.field "add" do
            json.array do
              @add.each do |item|
                json.object do
                  json.field "row_id", item.row_id
                  json.field "text", item.text
                  if position = item.position
                    json.field "position", position
                  end
                end
              end
            end
          end
        end
        unless @update.empty?
          json.field "update" do
            json.array do
              @update.each do |item|
                json.object do
                  json.field "id", item.id
                  write_update_field(json, "row_id", item.row_id)
                  write_update_field(json, "text", item.text)
                end
              end
            end
          end
        end
        json.field "remove", @remove unless @remove.empty?
        if order = @order
          json.field "order", order
        end
      end
    end

    private def write_update_field(json : JSON::Builder, name : String, value : UpdateItem::Value) : Nil
      case value
      when Omitted
        nil
      when Nil
        json.field name, nil
      when String
        json.field name, value
      end
    end

    def apply(state : State, snapshot : Inventory::Snapshot) : State
      items = state.items
      focus = state.focus
      if value = @focus
        focus = value
      end
      validate_text!(focus, "focus", MAX_FOCUS, allow_empty: true)

      @add.each do |addition|
        row_id, text = normalize_item(addition.row_id, addition.text, snapshot)
        item = Item.new(next_id(items), row_id, text)
        if position = addition.position
          index = Math.min(position - 1, items.size.to_i64).to_i32
          items.insert(index, item)
        else
          items << item
        end
      end

      @update.each do |change|
        index = items.index { |item| item.id == change.id }
        reject("Unknown plan item #{change.id.inspect}") unless index
        current = items[index]
        row_id_value = change.row_id
        text_value = change.text
        row_id = row_id_value.is_a?(Omitted) ? current.row_id : row_id_value
        text = text_value.is_a?(Omitted) ? current.text : text_value
        validated_row, validated_text = normalize_item(row_id, text, snapshot)
        items[index] = Item.new(current.id, validated_row, validated_text)
      end

      @remove.each do |id|
        index = items.index { |item| item.id == id }
        reject("Unknown plan item #{id.inspect}") unless index
        items.delete_at(index)
      end

      if order = @order
        reject("Order must contain every remaining item once") unless order.size == items.size && order.uniq.size == order.size
        by_id = items.to_h { |item| {item.id, item} }
        unless order.all? { |id| by_id.has_key?(id) }
          reject("Order references an unknown plan item")
        end
        items = order.map { |id| by_id[id] }
      end

      result = State.new(state.revision, focus, items)
      Patch.validate_state!(result)
      State.new(state.revision, focus, result.items.map { |item| Item.new(item.id, item.row_id, item.text) })
    end

    private def reject(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidPatch, message)
    end

    private def normalize_item(row_id : String?, text : String?, snapshot : Inventory::Snapshot) : {String?, String}
      value = text || ""
      reject("Plan item requires row_id or text") if blank_text?(row_id) && value.blank?
      validate_optional_text!(value, "plan item text")
      if row = row_id.try { |id| snapshot.resolve?(id) }
        return {row.id, value}
      end
      if row_id && !row_id.blank?
        ProjectError.raise_for(FailureCode::MissingID, "Unknown active inventory ID #{row_id.inspect}")
      end
      {nil, value}
    end

    private def next_id(items : Array(Item)) : String
      used = items.map(&.id).to_set
      max = items.compact_map do |item|
        if match = ITEM_ID_RE.match(item.id)
          match[1].to_i64
        end
      end.max? || 0_i64
      loop do
        max += 1
        candidate = "item-#{max}"
        return candidate unless used.includes?(candidate)
      end
    end

    private def validate_optional_value(value : UpdateItem::Value, label : String) : Nil
      case value
      when Omitted then nil
      when Nil     then nil
      when String  then validate_optional_text!(value, label)
      end
    end

    private def validate_optional_text!(value : String?, label : String) : Nil
      validate_text!(value, label, MAX_TEXT, allow_empty: true) if value
    end

    private def blank_text?(value : String?) : Bool
      value.nil? || value.blank?
    end

    private def validate_text!(value : String, label : String, limit : Int32, *, allow_empty : Bool) : Nil
      reject("#{label} must be valid UTF-8") unless value.valid_encoding?
      reject("#{label} must not contain NUL or line breaks") if value.includes?('\0') || value.includes?('\n') || value.includes?('\r')
      reject("#{label} is limited to #{limit} characters") if value.size > limit
      reject("#{label} must not be blank") if !allow_empty && value.blank?
    end

    def self.validate_state!(state : State) : Nil
      reject("Plan has more than #{MAX_ITEMS} items") if state.items.size > MAX_ITEMS
      validate_state_text!(state.focus, "Focus", MAX_FOCUS)
      ids = Set(String).new
      rows = Set(String).new
      state.items.each do |item|
        reject("Duplicate plan item id #{item.id.inspect}") unless ids.add?(item.id)
        validate_state_item!(item)
        if row_id = item.row_id
          reject("Duplicate plan row reference #{row_id.inspect}") unless rows.add?(row_id)
        end
      end
    end

    private def self.blank_text?(value : String?) : Bool
      value.nil? || value.blank?
    end

    private def self.validate_state_text!(value : String, label : String, limit : Int32) : Nil
      reject("#{label} must be valid UTF-8") unless value.valid_encoding?
      reject("#{label} must not contain NUL or line breaks") if value.includes?('\0') || value.includes?('\n') || value.includes?('\r')
      reject("#{label} is limited to #{limit} characters") if value.size > limit
    end

    private def self.validate_state_item!(item : Item) : Nil
      reject("Plan item #{item.id.inspect} requires row_id or text") if blank_text?(item.row_id) && item.text.blank?
      reject("Plan item #{item.id.inspect} text must be valid UTF-8") unless item.text.valid_encoding?
      reject("Plan item #{item.id.inspect} text must not contain NUL or line breaks") if item.text.includes?('\0') || item.text.includes?('\n') || item.text.includes?('\r')
      reject("Plan item #{item.id.inspect} has too much text") if item.text.size > MAX_TEXT
    end

    private def self.read_add(raw : String?) : Array(AddItem)
      return [] of AddItem unless raw

      RawJSON.array(raw).map_with_index do |entry, index|
        fields = RawJSON.object(entry)
        fields.each_key { |name| reject("Unknown add[#{index}] field #{name.inspect}") unless ADD_FIELDS.includes?(name) }
        row_value = fields["row_id"]?.try { |value| JSON.parse(value) }
        row_id = row_value.nil? || row_value.raw.nil? ? nil : (row_value.as_s? || reject("Expected add[#{index}].row_id to be a string or null"))
        text = fields["text"]?.try { |value| read_string(JSON.parse(value), "add[#{index}].text") } || ""
        position = fields["position"]?.try { |value| read_int(JSON.parse(value), "add[#{index}].position") }
        AddItem.new(row_id, text, position)
      end
    end

    private def self.read_update(raw : String?) : Array(UpdateItem)
      return [] of UpdateItem unless raw

      RawJSON.array(raw).map_with_index do |entry, index|
        fields = RawJSON.object(entry)
        fields.each_key { |name| reject("Unknown update[#{index}] field #{name.inspect}") unless UPDATE_FIELDS.includes?(name) }
        id = fields["id"]?.try { |value| read_string(JSON.parse(value), "update[#{index}].id") } || reject("Missing update[#{index}].id")
        row_id = read_update_value(fields["row_id"]?, "update[#{index}].row_id")
        text = read_update_value(fields["text"]?, "update[#{index}].text")
        UpdateItem.new(id, row_id, text)
      end
    end

    private def self.read_update_value(raw : String?, label : String) : UpdateItem::Value
      return Omitted.new unless raw
      value = JSON.parse(raw)
      return nil if value.raw.nil?
      value.as_s? || reject("Expected #{label} to be a string or null")
    end

    private def self.read_remove(raw : String?) : Array(String)
      return [] of String unless raw
      read_string_array(JSON.parse(raw), "remove")
    end

    private def self.read_string_array(value : JSON::Any, label : String) : Array(String)
      entries = value.as_a? || reject("Expected #{label} array")
      entries.map_with_index do |entry, index|
        entry.as_s? || reject("Expected string in #{label}[#{index}]")
      end
    end

    private def self.read_string(value : JSON::Any, label : String) : String
      value.as_s? || reject("Expected string for #{label}")
    end

    private def self.read_int(value : JSON::Any, label : String) : Int64
      value.as_i64? || reject("Expected integer for #{label}")
    end

    private def self.reject(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidPatch, message)
    end
  end

  struct Request
    DIGEST_VERSION = 1
    private FIELDS         = {"version", "operation_id", "expected_revision", "dry_run", "patch"}

    getter operation_id : OperationID
    getter expected_revision : Revision
    getter patch : Patch
    getter? dry_run : Bool
    getter sha256 : String

    def initialize(@patch : Patch, @expected_revision : Revision, @operation_id : OperationID, @dry_run : Bool = false)
      UpdateRequest.validate_operation_id!(@operation_id)
      UpdateRequest.validate_revision!(@expected_revision)
      @patch.validate!
      @sha256 = Digest::SHA256.hexdigest(digest_input)
    end

    def self.decode(content : String) : Outcome(self)
      reject("Expected UTF-8 plan request") unless content.valid_encoding?
      fields = RawJSON.object(content)
      fields.each_key { |name| reject("Unknown plan request field #{name.inspect}") unless FIELDS.includes?(name) }
      version = parse_int(fields["version"]?, "version")
      reject("Expected plan request version #{VERSION}") unless version == VERSION
      token = OperationID.new(parse_string(fields["operation_id"]?, "operation_id"))
      expected = parse_revision(fields["expected_revision"]?)
      dry_run = if raw = fields["dry_run"]?
                  value = JSON.parse(raw).as_bool?
                  reject("Expected boolean dry_run") if value.nil?
                  value
                else
                  false
                end
      patch = Patch.decode(fields["patch"]? || reject("Missing patch object")).value!
      Outcome(self).new(new(patch, expected, token, dry_run))
    rescue error : ProjectError
      Outcome(self).new(error.failure)
    rescue error : JSON::ParseException
      Outcome(self).new(Failure.new(FailureCode::InvalidPatch, error.message || "Malformed plan request JSON"))
    end

    def check_revision!(current_revision : Revision) : Nil
      UpdateRequest.check_revision!(@expected_revision, current_revision)
    end

    def changeset(before : State, after : State, current_revision : Revision) : Changeset
      check_revision!(current_revision)
      after_revision = Revision.new(current_revision.project_id, current_revision.number + 1)
      Changeset.new(before_revision: current_revision, after_revision: after_revision,
        before_json: Export.new(current_revision.number, before.focus, before.items).to_json,
        after_json: Export.new(after_revision.number, after.focus, after.items).to_json)
    end

    def receipt(changeset : Changeset) : Receipt
      Receipt.new(@operation_id, DIGEST_VERSION, @sha256, changeset.before_revision,
        changeset.after_revision, Digest::SHA256.hexdigest(changeset.after_json))
    end

    private def digest_input : String
      JSON.build do |json|
        json.object do
          json.field "version", DIGEST_VERSION
          json.field "command", "plan_doc"
          json.field "operation_id", @operation_id.value
          json.field "project_id", @expected_revision.project_id
          json.field "expected_revision", @expected_revision.number
          json.field "dry_run", @dry_run
          json.field "patch", @patch
        end
      end
    end

    private def self.parse_revision(raw : String?) : Revision
      fields = raw.try { |value| RawJSON.object(value) } || reject("Missing expected_revision")
      reject("Expected expected_revision fields project_id and number") unless fields.keys.sort! == %w[number project_id]
      project_id = parse_string(fields["project_id"]?, "expected_revision.project_id")
      number = parse_int(fields["number"]?, "expected_revision.number")
      Revision.new(project_id, number)
    end

    private def self.parse_string(raw : String?, label : String) : String
      raw.try { |value| JSON.parse(value).as_s? } || reject("Expected string for #{label}")
    end

    private def self.parse_int(raw : String?, label : String) : Int64
      raw.try { |value| JSON.parse(value).as_i64? } || reject("Expected integer for #{label}")
    end

    private def self.reject(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidPatch, message)
    end
  end

  record Changeset,
    before_revision : Revision,
    after_revision : Revision,
    before_json : String,
    after_json : String do
    include JSON::Serializable
  end

  record Receipt,
    operation_id : OperationID,
    request_version : Int32,
    request_sha256 : String,
    before_revision : Revision,
    after_revision : Revision,
    result_sha256 : String do
    include JSON::Serializable
  end
end
