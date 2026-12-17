module Catalyst
  module Rules
    class SelectMapToFilterMap < Rule
      SIDE_EFFECT_CALLS = {"<<", "[]=", "push", "concat", "clear", "delete", "unshift", "insert", "map!", "select!", "reject!"}

      def id : String
        "CAT-033"
      end

      def severity : String
        "info"
      end

      def description : String
        "Use single pass instead of `select` followed by `map`"
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = select_map_call(node)
        return [] of Result unless call
        return [] of Result if side_effects?(call)

        line = call.location.try(&.line_number) || 0
        col = call.name_location.try(&.column_number) || 0

        [Result.new(
          rule_id: id,
          severity: severity,
          message: "Use single pass instead of `select` followed by `map` (two intermediate arrays)",
          file: context.file,
          line: line,
          column: col,
          suggestion: "Combine into single pass: `arr.each { |x| result << transform(x) if condition(x) }`",
          confidence: "medium",
        )]
      end

      # # Combining two blocks is only sound when neither block mutates
      # # outside state; decline fixes when a block writes or calls a known
      # # mutator rather than pretending the order is interchangeable.
      private def side_effects?(call : Crystal::Call) : Bool
        target = call.obj.as?(Crystal::Call)
        return false unless target
        block_has_side_effects?(target.block) || block_has_side_effects?(call.block)
      end

      private def block_has_side_effects?(block : Crystal::Block?) : Bool
        return false unless block
        detector = SideEffectDetector.new
        block.accept(detector)
        detector.found?
      end

      private class SideEffectDetector < Crystal::Visitor
        getter? found : Bool = false

        def visit(node : Crystal::ASTNode) : Bool
          case node
          when Crystal::Assign, Crystal::OpAssign
            @found = true
            false
          when Crystal::Call
            if SelectMapToFilterMap::SIDE_EFFECT_CALLS.includes?(node.name)
              @found = true
              false
            else
              true
            end
          else
            true
          end
        end
      end

      private def select_map_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "map"

        target = node.obj
        return nil unless target.is_a?(Crystal::Call)
        return nil unless target.name == "select"

        node
      end

      Rule.all << self.new
    end
  end
end
