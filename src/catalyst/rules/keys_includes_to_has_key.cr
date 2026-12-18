module Catalyst
  module Rules
    class KeysIncludesToHasKey < Rule
      def id : String
        "CAT-030"
      end

      def severity : String
        "info"
      end

      def description : String
        "Use `has_key?` instead of `keys.includes?`"
      end

      def auto_fixable? : Bool
        true
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = keys_includes_call(node)
        return [] of Result unless call

        line = call.location.try(&.line_number) || 0
        col = call.name_location.try(&.column_number) || 0

        [Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `has_key?` instead of `keys.includes?`",
          file: context.file,
          line: line,
          column: col,
          suggestion: "Replace `keys.includes?` with `has_key?`",
          confidence: "high",
          fix_edit: keys_includes_edit(call)
        )]
      end

      # # Replace `keys.includes?` from the `keys` token through the
      # # `includes?` token. The AST identifies the exact call even when the
      # # line contains a second one or a similar string.
      private def keys_includes_edit(call : Crystal::Call) : FixEdit?
        target = call.obj.as?(Crystal::Call)
        start = target.try(&.name_location)
        finish = call.name_location
        return nil unless start && finish

        FixEdit.new(
          start.line_number,
          start.column_number,
          finish.line_number,
          finish.column_number + call.name.size - 1,
          "has_key?",
        )
      end

      private def keys_includes_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "includes?"
        return nil unless node.args.size == 1

        target = node.obj
        return nil unless target.is_a?(Crystal::Call)
        return nil unless target.name == "keys"
        return nil unless target.args.empty?
        return nil unless target.block.nil?

        node
      end

      Rule.all << self.new
    end
  end
end
