module Catalyst
  module Rules
    # # Detects `map` + `sum` and suggests using `sum` with a block.
    ##
    # # `map` creates an intermediate array then `sum` iterates over it.
    # # Using `sum` with a block avoids the allocation and double iteration.
    class MapSumToDirectSum < Rule
      def id : String
        "CAT-002"
      end

      def severity : String
        "warning"
      end

      def description : String
        "Use `sum` with a block instead of `map` followed by `sum`"
      end

      def auto_fixable? : Bool
        true
      end

      # # Check if node is `map{}.sum` or `map{}.sum(initial)`.
      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = map_sum_call(node)
        return [] of Result unless call

        suggestion = call.args.empty? ? "sum { ... }" : "sum(...) { ... }"
        [Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `sum` with a block instead of `map` followed by `sum`",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Replace `map{}.sum` with `#{suggestion}`",
          confidence: "high",
          fix_edit: sum_edit(call, context),
        )]
      end

      # # An initial value such as `.sum(0_i64)` lands *after* the block once
      # # the map is folded in, giving `sum { ... }(0_i64)` which does not
      # # parse. Moving it inside needs the block's text, so only the plain
      # # form is fixed.
      ##
      # # The span starts at `map` and ends at the `sum` method name. The
      # # replacement reuses the exact block text from the AST map call, so a
      # # nested block's closing brace is not swallowed.
      private def sum_edit(call : Crystal::Call, context : Context) : FixEdit?
        return nil unless call.args.empty?
        map = call.obj.as?(Crystal::Call)
        return nil unless map

        start = map.name_location
        finish = call.name_location
        return nil unless start && finish && start.line_number == finish.line_number
        tail = block_tail(context.line_text(start.line_number), map)
        return nil unless tail

        FixEdit.new(
          start.line_number,
          start.column_number,
          finish.line_number,
          finish.column_number + call.name.size - 1,
          "sum#{tail}",
        )
      end

      # # If node is `map{}.sum` or `map{}.sum(initial)`, return the outer call node.
      private def map_sum_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "sum"

        target = node.obj
        return nil unless target.is_a?(Crystal::Call)
        return nil unless target.name == "map"
        return nil unless target.block

        node
      end

      Rule.all << self.new
    end
  end
end
