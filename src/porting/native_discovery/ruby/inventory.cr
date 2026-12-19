require "deque"
require "./source"

module Porting::NativeDiscovery
  private class RubySourceInventory
    PROVIDER             = "chiasmus.native.ruby.source"
    VERSION              = "1"
    SYMBOL_INTERPOLATION = "ruby_eval_symbol_interpolation"
    private MAX_EVAL_DEPTH       = 8

    private alias Node = TreeSitter::Node
    private alias Bindings = Hash(String, Array(Binding))
    private record Binding, target : Node, symbol : String?
    private record Scope,
      namespace : String? = nil,
      owner : String? = nil,
      singleton_depth : Int32 = 0,
      in_method : Bool = false,
      nesting : Array(String) = [] of String
    private record EvalCall, call : Node, argument : Node, scope : Scope
    private record Unit,
      source : RubySource,
      heredocs : Hash(UInt32, Node) = {} of UInt32 => Node,
      open_heredocs : Deque(Node) = Deque(Node).new,
      bindings : Bindings = Bindings.new,
      calls : Array(EvalCall) = [] of EvalCall,
      known_names : Set(String) = Set(String).new

    private RUBY_KEYWORDS = %w[
      BEGIN END alias and begin break case class def defined do else elsif end ensure
      false for if in module next nil not or redo rescue retry return self super then
      true undef unless until when while yield __FILE__ __LINE__ __ENCODING__
    ]

    def initialize(@file : String, source : String, @diagnostics : Array(Discovery::Diagnostic))
      @source = RubySource.new(source)
      @items = [] of Item
      @line_starts = [0]
      source.to_slice.each_with_index do |byte, index|
        @line_starts << index + 1 if byte == 10
      end
    end

    def extract(root : Node) : Array(Item)
      scan(root, Unit.new(@source), Scope.new, 0)
      assign_occurrence_ids
    end

    private def scan(root : Node, unit : Unit, scope : Scope, depth : Int32) : Nil
      pending = [{root, scope}]
      while entry = pending.pop?
        node, current_scope = entry
        next unless child_scope = visit(node, current_scope, unit)
        (node.named_child_count.to_i - 1).downto(0) do |index|
          if child = node.named_child(index)
            pending << {child, child_scope}
          end
        end
      end

      unit.calls.each do |call|
        expand(call, unit, depth, root.language)
      end
    end

    private def visit(node : Node, scope : Scope, unit : Unit) : Scope?
      source = unit.source
      case node.type
      when "class", "module"
        return namespace_scope(node, scope, unit)
      when "singleton_class"
        return singleton_scope(node, scope, unit)
      when "method", "singleton_method"
        add_method(node, scope, unit)
        return scope.copy_with(in_method: true)
      when "assignment", "operator_assignment"
        if target = node.child_by_field_name("left")
          right = node.child_by_field_name("right") if node.type == "assignment"
          record_assignment(target, right, scope, unit)
        end
      when "call"
        return visit_eval(node, scope, unit) if eval_call?(node, source.text)
      when "heredoc_beginning"
        unit.open_heredocs << node
      when "heredoc_body"
        if opening = unit.open_heredocs.shift?
          unit.heredocs[opening.start_byte] = node
        end
      end
      scope
    end

    private def namespace_scope(node : Node, scope : Scope, unit : Unit) : Scope
      return scope unless (name = node.child_by_field_name("name")) && (spelling = namespace_spelling(name, unit.source.text))

      qualified = qualify_declaration(spelling, constant_namespace(scope))
      add(node.type, qualified, node, unit.source)
      unit.known_names.add(qualified)
      Scope.new(namespace: qualified, owner: qualified, nesting: [qualified] + scope.nesting)
    end

    private def singleton_scope(node : Node, scope : Scope, unit : Unit) : Scope
      receiver = node.child_by_field_name("value")
      if receiver.try(&.type) == "self"
        return scope.copy_with(singleton_depth: scope.singleton_depth + 1)
      end

      # Keep an occurrence for definitions on a dynamic singleton receiver.
      owner = receiver.try { |value| named_receiver(value, scope, unit) } ||
              "<singleton@#{physical_span(node, unit.source).start_byte}>"
      scope.copy_with(owner: owner, singleton_depth: 1, in_method: false)
    end

    private def eval_call?(node : Node, text : String) : Bool
      method = node.child_by_field_name("method")
      !!method && method.text(text).in?("class_eval", "module_eval")
    end

    private def add_method(node : Node, scope : Scope, unit : Unit) : Nil
      source = unit.source
      return unless name = node.child_by_field_name("name")
      owner = scope.owner
      depth = scope.singleton_depth
      if receiver = node.child_by_field_name("object")
        if receiver.type == "self"
          depth += 1
        else
          owner = named_receiver(receiver, scope, unit) || "<singleton@#{physical_span(receiver, source).start_byte}>"
          depth = 1
        end
      end
      separator = depth.zero? ? "#" : "." * depth
      method = name.text(source.text)
      qualified = if owner
                    "#{owner}#{separator}#{method}"
                  elsif depth > 0
                    "self#{separator}#{method}"
                  else
                    method
                  end
      add("method", qualified, node, source)
    end

    private def record_assignment(target : Node, right : Node?, scope : Scope, unit : Unit) : Nil
      case target.type
      when "constant", "scope_resolution"
        return unless (name = namespace_spelling(target, unit.source.text)) && (qualified = qualify_declaration(name, constant_namespace(scope)))
        add("const", qualified, target, unit.source)
        unit.known_names.add(qualified)
        entries = unit.bindings[qualified] ||= [] of Binding
        value = static_symbol(right, unit.source.text)
        entries << Binding.new(target, value)
      when "left_assignment_list", "destructured_left_assignment", "rest_assignment"
        target.each_named_child { |child| record_assignment(child, nil, scope, unit) }
      end
    end

    private def static_symbol(node : Node?, text : String) : String?
      return unless node && node.type == "simple_symbol"

      name = node.text(text).lchop(":")
      name if /\A[a-zA-Z_][a-zA-Z0-9_]*[?!]?\z/.matches?(name) && !RUBY_KEYWORDS.includes?(name)
    end

    private def visit_eval(node : Node, scope : Scope, unit : Unit) : Scope?
      argument = node.child_by_field_name("arguments").try(&.named_children.find { |child| child.type != "comment" })
      if argument
        unit.calls << EvalCall.new(node, argument, scope)
      elsif node.child_by_field_name("block")
        if target = eval_scope(node, scope, unit)
          # A block changes self and the method target. Constants still
          # follow the surrounding block's lexical namespace.
          return target.copy_with(namespace: scope.namespace, nesting: scope.nesting)
        end
        diagnose("ruby_eval_dynamic_receiver", "Cannot determine the Ruby eval receiver from its lexical scope", node, unit.source)
        return nil
      end
      scope
    end

    private def expand(call : EvalCall, unit : Unit, depth : Int32, language : TreeSitter::Language) : Nil
      source = unit.source
      if depth >= MAX_EVAL_DEPTH
        diagnose("ruby_eval_depth_limit", "Ruby eval nesting exceeds #{MAX_EVAL_DEPTH} literal levels", call.call, source)
        return
      end
      unless scope = eval_scope(call.call, call.scope, unit)
        diagnose("ruby_eval_dynamic_receiver", "Cannot determine the Ruby eval receiver from its lexical scope", call.call, source)
        return
      end

      decoded = RubyEvalLiteral.new(source, unit.heredocs).decode(call.argument) do |node, code, message|
        value = interpolated_symbol(node, call, unit) if code == "ruby_eval_interpolation"
        if value
          value
        else
          diagnose(code, message, node, source)
          nil
        end
      end
      return unless decoded

      embedded = decoded.source
      unless embedded.text.valid_encoding?
        diagnose("ruby_eval_encoding", "Ruby eval string does not decode to UTF-8", call.argument, source)
        return
      end
      parser = @parser ||= TreeSitter::Parser.new(language: language)
      tree = parser.parse(embedded.text)
      root = tree.root_node
      if root.has_error? && decoded.interpolations.empty?
        diagnose("ruby_eval_syntax_error", "Parser recovered from syntax errors in Ruby eval literal", Span.from_error(root), embedded)
        return
      end

      decoded.interpolations.each do |replacement|
        if root.has_error? || !method_body_call_selector?(root, replacement)
          diagnose("ruby_eval_interpolation", "Ruby eval interpolation must be an identifier call inside a method body", replacement.original, source)
          return
        end
      end
      decoded.interpolations.each do |replacement|
        diagnose(SYMBOL_INTERPOLATION, "Projected a Ruby method whose body calls a statically assigned symbol", replacement.original, source)
      end
      scan(root, Unit.new(embedded, known_names: unit.known_names), scope, depth + 1)
      tree.root_node
      parser.language
    end

    private def interpolated_symbol(node : Node, call : EvalCall, unit : Unit) : String?
      return unless (constant = node.named_child(0)) && node.named_child_count == 1 && constant.type == "constant"
      key = qualify_declaration(constant.text(unit.source.text), constant_namespace(call.scope))
      return unless key && (bindings = unit.bindings[key]?)
      return unless bindings.all?(&.symbol) && established_binding?(bindings, call.call)

      # A fixed identifier verifies the syntactic position without selecting
      # which of the possible runtime symbols the enclosing Ruby branch uses.
      "_porting_static_eval_selector"
    end

    private def established_binding?(bindings : Array(Binding), call : Node) : Bool
      prior = bindings.select { |binding| binding.target.start_byte < call.start_byte }
      assignments = prior.compact_map(&.target.parent)
      containers = assignments.compact_map(&.parent)
      assignments.any? do |assignment|
        container = assignment.parent
        next false unless container
        case container.type
        when "program", "body_statement"
          precedes?(assignment, call)
        when "then", "else"
          branch = container.parent
          !!branch && exhaustive_conditional?(branch, containers) && precedes?(branch, call)
        when "begin"
          precedes?(container, call) && rescue_bindings?(container, containers)
        else
          false
        end
      end
    end

    private def precedes?(statement : Node, call : Node) : Bool
      container = statement.parent
      current = call
      while parent = current.parent
        return statement.end_byte <= current.start_byte if parent == container

        current = parent
      end
      false
    end

    private def exhaustive_conditional?(branch : Node, containers : Array(Node)) : Bool
      branch.type.in?("if", "unless") &&
        containers.includes?(branch.child_by_field_name("consequence")) &&
        containers.includes?(branch.child_by_field_name("alternative"))
    end

    private def rescue_bindings?(node : Node, containers : Array(Node)) : Bool
      node.named_children.all? do |child|
        child.type != "rescue" || containers.includes?(child.child_by_field_name("body"))
      end
    end

    private def method_body_call_selector?(root : Node, replacement : RubyEvalLiteral::Replacement) : Bool
      token = root.named_descendant_for_byte_range(replacement.start.to_u32, replacement.finish.to_u32)
      return false unless token && token.type == "identifier" && token.start_byte == replacement.start && token.end_byte == replacement.finish
      return false unless (call = token.parent) && call.type == "call" && call.child_by_field_name("method") == token
      return false unless call.child_by_field_name("arguments").try(&.start_byte) == token.end_byte

      inside_method_body?(call)
    end

    private def inside_method_body?(call : Node) : Bool
      current = call.parent
      while current
        if current.type.in?("method", "singleton_method")
          body = current.child_by_field_name("body")
          return !!body && call.start_byte >= body.start_byte && call.end_byte <= body.end_byte
        end
        return false if current.type.in?("class", "module", "singleton_class")
        current = current.parent
      end
      false
    end

    private def eval_scope(call : Node, scope : Scope, unit : Unit) : Scope?
      receiver = call.child_by_field_name("receiver")
      if receiver.nil? || receiver.type == "self"
        return if scope.in_method || !(owner = scope.owner)
        return scope.copy_with(namespace: owner, nesting: [owner])
      end

      if scope.owner.nil? && !scope.in_method && top_level_class_receiver?(receiver, unit.source.text)
        return Scope.new(owner: "Object")
      end

      if owner = named_receiver(receiver, scope, unit)
        Scope.new(namespace: owner, owner: owner, nesting: [owner])
      end
    end

    # The ordinary top-level main object is an instance of Object.
    private def top_level_class_receiver?(receiver : Node, text : String) : Bool
      receiver.type == "call" &&
        receiver.child_by_field_name("receiver").try(&.type) == "self" &&
        receiver.child_by_field_name("method").try(&.text(text)) == "class" &&
        receiver.child_by_field_name("arguments").nil? &&
        receiver.child_by_field_name("block").nil?
    end

    private def named_receiver(node : Node, scope : Scope, unit : Unit) : String?
      return unless name = namespace_spelling(node, unit.source.text)
      return name.lchop("::") if name.starts_with?("::")
      return name if scope.nesting.empty?

      first = name.split("::", 2).first
      scope.nesting.each do |namespace|
        if unit.known_names.includes?("#{namespace}::#{first}")
          return "#{namespace}::#{name}"
        end
      end
      name if unit.known_names.includes?(first)
    end

    private def constant_namespace(scope : Scope) : String?
      return scope.namespace if scope.singleton_depth.zero?

      owner = scope.owner || "self"
      "#{owner}::#{"<singleton>" * scope.singleton_depth}"
    end

    private def namespace_spelling(node : Node, source : String) : String?
      case node.type
      when "constant"
        node.text(source)
      when "scope_resolution"
        return unless name = node.child_by_field_name("name")
        return "::#{name.text(source)}" unless scope = node.child_by_field_name("scope")
        return unless prefix = namespace_spelling(scope, source)

        "#{prefix}::#{name.text(source)}"
      end
    end

    private def qualify_declaration(name : String, namespace : String?) : String
      return qualify_reference(name, namespace) if name.includes?("::")

      namespace ? "#{namespace}::#{name}" : name
    end

    private def qualify_reference(name : String, namespace : String?) : String
      return name.lchop("::") if name.starts_with?("::")
      return name unless namespace

      parts = namespace.split("::")
      first = name.split("::", 2).first
      # Preserve an explicit reference to a known lexical ancestor.
      if index = parts.rindex(first)
        return (parts.first(index) << name).join("::")
      end
      "#{namespace}::#{name}"
    end

    private def add(kind : String, name : String, node : Node, source : RubySource) : Nil
      @items << Item.new(id: "#{@file}::#{kind}::#{name}", kind: kind, scope: "source",
        name: name, file: @file, span: physical_span(node, source))
    end

    private def assign_occurrence_ids : Array(Item)
      frequencies = @items.map(&.id).tally
      reserved = frequencies.keys.to_set
      @items.sort_by! { |item| {occurrence_start(item), item.id} }.map! do |item|
        next item if frequencies[item.id] == 1

        name = "#{item.name} [ruby:#{occurrence_start(item)}]"
        prefix = "#{@file}::#{item.kind}::"
        until reserved.add?(prefix + name)
          name += "#"
        end
        item.copy_with(name: name, id: prefix + name)
      end
    end

    private def occurrence_start(item : Item) : Int32
      span = item.span || raise "Ruby declarations must have a physical source span"
      span.start_byte
    end

    private def diagnose(code : String, message : String, node : Node, source : RubySource) : Nil
      @diagnostics << Discovery::Diagnostic.new(code, message, physical_span(node, source))
    end

    private def diagnose(code : String, message : String, span : Span, source : RubySource) : Nil
      @diagnostics << Discovery::Diagnostic.new(code, message, physical_span(span.start_byte, span.end_byte, source))
    end

    private def physical_span(node : Node, source : RubySource) : Span
      physical_span(node.start_byte.to_i, node.end_byte.to_i, source)
    end

    private def physical_span(start : Int32, finish : Int32, source : RubySource) : Span
      from, to = source.physical_range(start, finish)
      start_line = @line_starts.bsearch_index { |offset| offset > from } || @line_starts.size
      end_line = @line_starts.bsearch_index { |offset| offset > to } || @line_starts.size
      Span.new(from, to, start_line, from - @line_starts[start_line - 1], end_line, to - @line_starts[end_line - 1])
    end
  end
end
