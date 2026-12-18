module Catalyst
  module Rules
    # # Detects `select`/`filter` + `first`/`first?` and suggests `find!`/`find`.
    ##
    # # `select` allocates an array with all matching elements then takes
    # # the first. `find`/`find!` short-circuits on the first match without
    # # allocating a full filtered array.
    class SelectFirstToFind < Rule
      SELECT_METHODS = {"select", "filter"}

      def id : String
        "CAT-008"
      end

      def severity : String
        "warning"
      end

      def description : String
        "Use `find`/`find!` instead of `select`/`filter` + `first`/`first?`"
      end

      def auto_fixable? : Bool
        true
      end

      # # Check if node is `select{}.first` / `select{}.first?`.
      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = select_first_call(node)
        return [] of Result unless call

        filter_call = call.obj
        return [] of Result unless filter_call

        [select_first_result(call, filter_call, context)]
      end

      private def select_first_result(call : Crystal::Call, filter_call : Crystal::ASTNode,
                                      context : Context) : Result
        replacement = call.name == "first?" ? "find" : "find!"
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `#{replacement}` instead of `select`/`filter` + `#{call.name}`",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Replace `select{}/filter{}.#{call.name}` with `#{replacement}`",
          confidence: "high",
          fix_edit: find_edit(filter_call, call, context, replacement),
        )
      end

      # # Rewrite the `select`/`filter` call and its `first` suffix from the
      # # AST spans. The block text is reused verbatim, so an enclosing block's
      # # closing brace is not swallowed. A multi-line chain is reported but
      # # not rewritten.
      private def find_edit(filter_call : Crystal::ASTNode, call : Crystal::Call,
                            context : Context, replacement : String) : FixEdit?
        select_call = filter_call.as?(Crystal::Call)
        return nil unless select_call && select_call.block

        start = select_call.name_location
        finish = call.name_location
        return nil unless start && finish && start.line_number == finish.line_number
        tail = block_tail(context.line_text(start.line_number), select_call)
        return nil unless tail

        FixEdit.new(
          start.line_number,
          start.column_number,
          finish.line_number,
          finish.column_number + call.name.size - 1,
          "#{replacement}#{tail}",
        )
      end

      # # If node is `select{}.first` / `{}.first?`, return the outer call node.
      # # Requires a single-param block: `select { |x, i| ... }.first`
      # # cannot become `find` (it yields element only — the index is lost).
      private def select_first_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "first" || node.name == "first?"
        return nil unless node.args.empty?

        target = node.obj
        return nil unless target.is_a?(Crystal::Call)
        return nil unless target.name.in?(SELECT_METHODS)
        return nil unless block = target.block
        # 0 (`it`), 1 (`|x|`, `&.`, `|*a|`) are safe; 2+ would drop params.
        return nil unless block.args.size <= 1

        node
      end

      Rule.all << self.new
    end
  end
end
