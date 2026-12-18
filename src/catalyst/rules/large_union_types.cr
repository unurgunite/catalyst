module Catalyst
  module Rules
    class LargeUnionTypes < Rule
      THRESHOLD = 4

      @threshold = THRESHOLD

      def configure(params : Hash(String, YAML::Any)) : Nil
        @threshold = int_param(params, "threshold", THRESHOLD)
      end

      def id : String
        "CAT-016"
      end

      def severity : String
        "info"
      end

      def description : String
        "Large union types (#{@threshold}+ non-Nil types) — consider refactoring"
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        candidate = large_union_def(node)
        return [] of Result unless candidate

        def_node, total = candidate
        [union_result(def_node, total, context)]
      end

      private def large_union_def(node : Crystal::ASTNode) : {Crystal::Def, Int32}?
        return nil unless node.is_a?(Crystal::Def)
        return nil unless (return_type = node.return_type).is_a?(Crystal::Union)
        # `Nil` members don't count: nilable unions are idiomatic Crystal,
        # not a refactoring smell. Only explicit annotations are visible —
        # unannotated defs are out of reach without type inference.
        total = non_nil_member_count(return_type)
        return nil unless total >= @threshold

        {node, total}
      end

      private def union_result(def_node : Crystal::Def, total : Int32, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Method `#{def_node.name}` returns a union of #{total} non-Nil types (#{@threshold}+) — consider refactoring",
          file: context.file,
          line: def_node.location.try(&.line_number) || 0,
          column: def_node.name_location.try(&.column_number) || 0,
          suggestion: "Reduce union size or refactor using a struct/class hierarchy",
          confidence: "medium"
        )
      end

      private def non_nil_member_count(type : Crystal::ASTNode) : Int32
        if type.is_a?(Crystal::Union)
          type.types.sum { |member| non_nil_member_count(member) }
        elsif type.is_a?(Crystal::Path) && type.names == ["Nil"]
          0
        else
          1
        end
      end

      Rule.all << self.new
    end
  end
end
