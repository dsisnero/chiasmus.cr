require "../../discovery"
require "../span"

module Porting
  module NativeDiscovery
    module Providers
      # Discovers source occurrences of RSpec declarations from a borrowed Ruby AST.
      class RSpec < Porting::Discovery::Augmenter(TreeSitter::Node)
        private alias DiscoveryModel = Porting::Discovery

        GLOB_OPTION  = "rspec.test_glob"
        DEFAULT_GLOB = "**/*_spec.rb"

        def initialize(@source_occurrences : Bool = false)
        end

        def descriptor : DiscoveryModel::Descriptor
          DiscoveryModel::Descriptor.new("chiasmus.rspec", @source_occurrences ? "2" : "1", "ruby")
        end

        def discover(context : DiscoveryModel::Context(TreeSitter::Node)) : DiscoveryModel::AugmentationResult
          glob = context.options[GLOB_OPTION]? || DEFAULT_GLOB
          if glob.blank?
            diagnostic = DiscoveryModel::Diagnostic.new("rspec_invalid_scope", "RSpec test glob must contain a pattern")
            return DiscoveryModel::AugmentationResult.new(DiscoveryModel::Status::Failed, diagnostics: [diagnostic])
          end

          path = Path.posix(context.file_path.tr("\\", "/")).normalize.to_s
          unless path.ends_with?(".rb") && File.match?(glob, path)
            diagnostic = DiscoveryModel::Diagnostic.new("rspec_scope_excluded", "File is outside the RSpec test glob", metadata: {"glob" => glob})
            return DiscoveryModel::AugmentationResult.new(DiscoveryModel::Status::Ok, diagnostics: [diagnostic])
          end

          Scan.new(context.source, @source_occurrences).discover(context.root)
        end

        private class Scan
          private GROUPS             = %w[example_group describe context fdescribe fcontext xdescribe xcontext]
          private EXAMPLES           = %w[it specify example focus fit fspecify fexample skip xit xspecify xexample pending]
          private SHARED_DEFINITIONS = %w[shared_examples shared_examples_for shared_context]
          private SHARED_REFERENCES  = %w[include_examples include_context it_behaves_like it_should_behave_like]
          private DEFERRED_BLOCKS    = %w[before after around prepend_before append_before prepend_after append_after let let! subject subject! define_method define_singleton_method proc lambda]
          private CONDITIONAL_NODES  = %w[if elsif unless if_modifier unless_modifier conditional while until while_modifier until_modifier for case case_match when in_clause rescue rescue_modifier else ensure operator_assignment binary]
          # This projection applies only after identifying a genuine bare `it`
          # call with a string argument. The historical inventory stops at the
          # first quote of either kind and keeps raw escapes and whitespace.
          private LEGACY_NAME = /\Ait[^\S\r\n]+["'](.+?)["']/

          private record Scope,
            owner : String? = nil,
            template : Bool = false,
            dynamic_context : String? = nil,
            configuration_receiver : String? = nil,
            skipped : Bool = false,
            focused : Bool = false

          private record Pending, node : TreeSitter::Node, scope : Scope

          private enum DescriptionKind
            Literal
            Interpolated
            Dynamic
            Anonymous
          end

          private record Description, text : String, kind : DescriptionKind do
            def anonymous? : Bool
              kind.anonymous? || (kind.literal? && text.empty?)
            end
          end

          @pending = [] of Pending
          @candidates = [] of DiscoveryModel::Candidate
          @diagnostics = [] of DiscoveryModel::Diagnostic

          def initialize(@source : String, @source_occurrences : Bool)
          end

          def discover(root : TreeSitter::Node) : DiscoveryModel::AugmentationResult
            if root.has_error?
              problem = root
              while child = problem.children.find(&.has_error?)
                problem = child
              end
              @diagnostics << DiscoveryModel::Diagnostic.new("rspec_syntax_error", "Ruby parser reported a syntax error", span: DiscoveryModel::Span.from_node(problem))
            end

            @pending << Pending.new(root, Scope.new)
            while current = @pending.pop?
              visit(current.node, current.scope)
            end

            status = if root.has_error? && @candidates.empty?
                       DiscoveryModel::Status::Failed
                     elsif @diagnostics.empty?
                       DiscoveryModel::Status::Ok
                     else
                       DiscoveryModel::Status::Partial
                     end
            DiscoveryModel::AugmentationResult.new(status, @source_occurrences ? source_candidates : @candidates, @diagnostics)
          end

          private def visit(node : TreeSitter::Node, scope : Scope) : Nil
            case node.type
            when "call"
              visit_call(node, scope)
            when "class", "module"
              enqueue(node.child_by_field_name("body"), scope) unless scope.owner
            when "assignment"
              enqueue(node.child_by_field_name("right"), scope)
            when "program", "body_statement", "block_body", "begin", "parenthesized_statements", "then", "do", "ERROR"
              enqueue_children(node, scope)
            when .in?(CONDITIONAL_NODES)
              enqueue_children(node, scope.copy_with(dynamic_context: node.type))
            end
          end

          private def visit_call(node : TreeSitter::Node, scope : Scope) : Nil
            return unless method = node.child_by_field_name("method")

            dsl = method.text(@source)
            receiver = node.child_by_field_name("receiver")
            case dsl
            when .in?(GROUPS), .in?(SHARED_DEFINITIONS)
              visit_group(node, dsl, scope) if rspec_receiver?(receiver, group: true)
            when .in?(EXAMPLES)
              visit_example(node, dsl, scope) if scope.owner && rspec_receiver?(receiver)
            when .in?(SHARED_REFERENCES)
              visit_shared_reference(node, dsl, scope) if scope.owner && rspec_receiver?(receiver)
            else
              visit_other_call(node, dsl, receiver, scope)
            end
          end

          private def rspec_receiver?(receiver : TreeSitter::Node?, *, group : Bool = false) : Bool
            return true unless receiver
            receiver.type == "self" || (group && qualified_rspec?(receiver))
          end

          private def visit_other_call(node : TreeSitter::Node, dsl : String, receiver : TreeSitter::Node?, scope : Scope) : Nil
            case dsl
            when .in?(DEFERRED_BLOCKS)
              # These blocks run outside RSpec's group-definition context.
            when "configure"
              config = configuration_parameter(node) if receiver && qualified_rspec?(receiver)
              enqueue(block_body(node), scope.copy_with(dynamic_context: dsl, configuration_receiver: config || scope.configuration_receiver))
            when "alias_example_to", "alias_example_group_to"
              if receiver && receiver.type == "identifier" && receiver.text(@source) == scope.configuration_receiver
                description = describe_argument(first_argument(node), group: true)
                diagnose("rspec_dynamic_dsl", "RSpec configuration creates a DSL alias", node, dsl, scope, description)
              end
            else
              enqueue(block_body(node), scope.copy_with(dynamic_context: dsl))
            end
          end

          private def configuration_parameter(node : TreeSitter::Node) : String?
            block = node.child_by_field_name("block")
            parameters = block.try(&.child_by_field_name("parameters"))
            parameters.try(&.named_children.find(&.type.==("identifier"))).try(&.text(@source))
          end

          private def qualified_rspec?(node : TreeSitter::Node) : Bool
            node.type.in?("constant", "scope_resolution") && node.text(@source).in?("RSpec", "::RSpec")
          end

          private def visit_group(node : TreeSitter::Node, dsl : String, scope : Scope) : Nil
            description = describe_argument(first_argument(node), group: true)
            shared = dsl.in?(SHARED_DEFINITIONS)
            if shared
              diagnose("rspec_shared_definition", "Shared declaration is a template", node, dsl, scope, description)
            elsif !description.kind.literal?
              diagnose("rspec_dynamic_group", "Group description depends on Ruby evaluation", node, dsl, scope, description)
            end
            if forwarded_block?(node)
              diagnose("rspec_dynamic_block", "Group block is supplied by a Ruby expression", node, dsl, scope, description)
            end

            owner = description.text.empty? ? "(anonymous #{dsl})" : description.text
            owner = "#{scope.owner} / #{owner}" if scope.owner
            group_scope = scope.copy_with(
              owner: owner,
              template: scope.template || shared,
              skipped: scope.skipped || dsl.in?("xdescribe", "xcontext"),
              focused: scope.focused || dsl.in?("fdescribe", "fcontext"),
            )
            enqueue(block_body(node), group_scope)
          end

          private def visit_shared_reference(node : TreeSitter::Node, dsl : String, scope : Scope) : Nil
            description = describe_argument(first_argument(node), group: true)
            diagnose("rspec_shared_reference", "Shared reference requires runtime expansion", node, dsl, scope, description)
          end

          private def visit_example(node : TreeSitter::Node, dsl : String, scope : Scope) : Nil
            argument = first_argument(node)
            description = describe_argument(argument)
            if scope.dynamic_context
              diagnose("rspec_dynamic_context", "Example is declared in a conditional or generated context", node, dsl, scope, description)
            end
            forwarded = forwarded_block?(node)
            if forwarded
              diagnose("rspec_dynamic_block", "Example block is supplied by a Ruby expression", node, dsl, scope, description)
            end
            if description.anonymous?
              diagnose("rspec_anonymous_example", "Example has no source description", node, dsl, scope, description)
              return unless @source_occurrences
            end
            if description.kind.dynamic? || description.kind.interpolated?
              diagnose("rspec_dynamic_description", "Example description depends on Ruby evaluation", node, dsl, scope, description)
              return if description.kind.dynamic? && !@source_occurrences
            end

            legacy = legacy_name(node, argument, dsl)
            metadata = evidence(dsl, scope, description)
            metadata["name_projection"] = legacy ? "legacy_regex" : "source"
            metadata["example_status"] = forwarded ? "dynamic" : example_status(node, dsl, scope)
            @candidates << DiscoveryModel::Candidate.new(legacy || description.text, DiscoveryModel::Span.from_node(node), scope.owner, metadata)
          end

          # Source inventory counts lexical declarations, never runtime expansions.
          # Reserve all original labels before allocating location-based identities.
          private def source_candidates : Array(DiscoveryModel::Candidate)
            counts = @candidates.tally_by(&.name)
            reserved = @candidates.map(&.name).to_set
            @candidates.map do |candidate|
              metadata = candidate.metadata
              metadata["inventory"] = "source_occurrences"
              metadata["legacy_name"] = candidate.name
              name = candidate.name
              dynamic = metadata["description_kind"] != "literal" || metadata["dynamic_context"]? == "true"
              if counts[name] > 1 || dynamic || name.empty? || name.each_char.any?(&.control?)
                span = candidate.span || raise ArgumentError.new("RSpec source occurrence has no span")
                base = name.empty? ? "(anonymous #{metadata["dsl"]})" : name
                base = base.inspect if base.each_char.any?(&.control?)
                name = "#{base} [rspec:#{span.start_byte}]"
                while reserved.includes?(name)
                  name += "#"
                end
                reserved << name
              end
              DiscoveryModel::Candidate.new(name, candidate.span, candidate.owner, metadata)
            end
          end

          # Records status indicated by supported aliases and lexical block syntax.
          private def example_status(node : TreeSitter::Node, dsl : String, scope : Scope) : String
            return "skipped" if scope.skipped || dsl.in?("skip", "xit", "xspecify", "xexample")
            return "pending" if dsl == "pending" || !node.child_by_field_name("block")
            return "focused" if scope.focused || dsl.in?("focus", "fit", "fspecify", "fexample")
            "declared"
          end

          private def legacy_name(node : TreeSitter::Node, argument : TreeSitter::Node?, dsl : String) : String?
            return unless dsl == "it" && argument && argument.type.in?("string", "chained_string")

            start = node.start_byte.to_i
            column = node.start_point.column.to_i
            return unless @source.byte_slice(start - column, column).blank?

            prefix = @source.byte_slice(start, argument.end_byte.to_i - start)
            LEGACY_NAME.match(prefix).try(&.[1])
          end

          private def first_argument(node : TreeSitter::Node) : TreeSitter::Node?
            node.child_by_field_name("arguments").try(&.named_children.find { |argument| !argument.extra? })
          end

          private def describe_argument(argument : TreeSitter::Node?, *, group : Bool = false) : Description
            return Description.new("", DescriptionKind::Anonymous) unless argument

            case argument.type
            when "string"
              literal_description(argument)
            when "chained_string"
              parts = argument.named_children.select(&.type.==("string")).map { |part| literal_description(part) }.to_a
              kind = parts.any?(&.kind.interpolated?) ? DescriptionKind::Interpolated : DescriptionKind::Literal
              Description.new(parts.join(&.text), kind)
            when "delimited_symbol", "simple_symbol", "constant", "scope_resolution"
              return group_description(argument) if group
              Description.new(argument.text(@source), DescriptionKind::Dynamic)
            when "nil", "block_argument"
              Description.new("", DescriptionKind::Anonymous)
            else
              Description.new(argument.text(@source), DescriptionKind::Dynamic)
            end
          end

          private def group_description(argument : TreeSitter::Node) : Description
            return literal_description(argument) if argument.type == "delimited_symbol"
            return Description.new(argument.text(@source).lchop(':'), DescriptionKind::Literal) if argument.type == "simple_symbol"
            Description.new(argument.text(@source), DescriptionKind::Literal)
          end

          private def literal_description(node : TreeSitter::Node) : Description
            return Description.new(node.text(@source), DescriptionKind::Dynamic) if node.has_error? || node.child_count < 2

            start = node.child(0).end_byte.to_i
            finish = node.child(node.child_count.to_i - 1).start_byte.to_i
            text = @source.byte_slice(start, finish - start)
            kind = node.named_children.any?(&.type.==("interpolation")) ? DescriptionKind::Interpolated : DescriptionKind::Literal
            Description.new(text, kind)
          end

          private def block_body(node : TreeSitter::Node) : TreeSitter::Node?
            node.child_by_field_name("block").try(&.child_by_field_name("body"))
          end

          private def forwarded_block?(node : TreeSitter::Node) : Bool
            node.child_by_field_name("arguments").try(&.named_children.any?(&.type.==("block_argument"))) || false
          end

          private def enqueue(node : TreeSitter::Node?, scope : Scope) : Nil
            @pending << Pending.new(node, scope) if node
          end

          private def enqueue_children(node : TreeSitter::Node, scope : Scope) : Nil
            (node.named_child_count.to_i - 1).downto(0) do |index|
              enqueue(node.named_child(index), scope)
            end
          end

          private def evidence(dsl : String, scope : Scope, description : Description) : Hash(String, String)
            metadata = {"dsl" => dsl, "description" => description.text, "description_kind" => description.kind.to_s.downcase}
            if owner = scope.owner
              metadata["owner"] = owner
            end
            metadata["template"] = "true" if scope.template
            if context = scope.dynamic_context
              metadata["dynamic_context"] = "true"
              metadata["context_kind"] = context
            end
            metadata
          end

          private def diagnose(code : String, message : String, node : TreeSitter::Node, dsl : String, scope : Scope, description : Description) : Nil
            @diagnostics << DiscoveryModel::Diagnostic.new(code, message, span: DiscoveryModel::Span.from_node(node), metadata: evidence(dsl, scope, description))
          end
        end
      end
    end
  end
end
