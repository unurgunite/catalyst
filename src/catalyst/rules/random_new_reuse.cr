module Catalyst
  module Rules
    class RandomNewReuse < Rule
      def id : String
        "CAT-043"
      end

      def severity : String
        "info"
      end

      def description : String
        "Reuse `Random.new` instance instead of creating each call"
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = random_new_call(node)
        return [] of Result unless call

        [random_result(call, context)]
      end

      private def random_new_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "new"
        obj = node.obj.as?(Crystal::Path)
        return nil unless obj && obj.names == ["Random"]

        node
      end

      private def random_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Reuse `Random.new` instance instead of creating each call",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Store `Random.new` in a constant: `RAND = Random.new`",
          confidence: "medium",
        )
      end

      Rule.all << self.new
    end
  end
end
