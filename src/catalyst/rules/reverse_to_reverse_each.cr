module Catalyst
  module Rules
    # # Detects `reverse.each` and suggests `reverse_each`.
    ##
    # # `Array#reverse` creates a new reversed array.
    # # `Array#reverse_each` iterates backwards without allocation.
    class ReverseToReverseEach < Rule
      def id : String
        "CAT-007"
      end

      def severity : String
        "info"
      end

      def description : String
        "Use `reverse_each` instead of `reverse.each`"
      end

      def auto_fixable? : Bool
        true
      end

      # # Check if node is `reverse.each` (no args, no block on reverse).
      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = reverse_each_call(node)
        return [] of Result unless call

        [reverse_result(call, context)]
      end

      private def reverse_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `reverse_each` instead of `reverse.each`",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Replace `reverse.each` with `reverse_each`",
          confidence: "high",
          fix_edit: reverse_each_edit(call),
        )
      end

      # # Replace `reverse.each` from the `reverse` token through the `each`
      # # token; the receiver dot and any block stay in place.
      private def reverse_each_edit(call : Crystal::Call) : FixEdit?
        target = call.obj.as?(Crystal::Call)
        start = target.try(&.name_location)
        finish = call.name_location
        return nil unless start && finish

        FixEdit.new(
          start.line_number,
          start.column_number,
          finish.line_number,
          finish.column_number + call.name.size - 1,
          "reverse_each",
        )
      end

      # # If node is `reverse.each`, return the outer call node.
      private def reverse_each_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "each"
        return nil unless node.args.empty?
        return nil unless (target = node.obj).is_a?(Crystal::Call)
        return nil unless target.name == "reverse"
        return nil unless target.args.empty?
        return nil unless target.block.nil?
        node
      end

      Rule.all << self.new
    end
  end
end
