module Catalyst
  module Rules
    # # Detects `sort.first` / `sort.last` and suggests `min` / `max`.
    ##
    # # Using `sort` + `first`/`last` allocates a temporary sorted array
    # # then takes one element. `min`/`max` finds the extremum in O(n)
    # # without allocating a full sorted copy.
    class SortFirstToMin < Rule
      def id : String
        "CAT-001"
      end

      def severity : String
        "warning"
      end

      def description : String
        "Use `min`/`max` instead of `sort`.`first`/`sort`.`last`"
      end

      def auto_fixable? : Bool
        true
      end

      # # Check if node is `sort.first` or `sort.last`.
      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = sort_first_or_last_call(node)
        return [] of Result unless call

        replacement = call.name == "first" ? "min" : "max"
        line = call.location.try(&.line_number) || 0
        col = call.name_location.try(&.column_number) || 0
        fix = build_fix(call, target_of(call), context.line_text(line), replacement)

        [Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `#{replacement}` instead of `sort`.`#{call.name}`",
          file: context.file,
          line: line,
          column: col,
          suggestion: "Replace `sort.#{call.name}` with `#{replacement}`",
          confidence: "high",
          fix_replacement: fix,
        )]
      end

      # # Rewrite only the `sort.first`/`sort.last` span located by the AST.
      # # A textual search would match inside a longer identifier (`unsort`)
      # # or a regex literal (`/sort.first/`); if the span is not exactly the
      # # expected call, decline the fix instead of guessing.
      private def build_fix(call : Crystal::Call, target : Crystal::Call?, line_text : String, replacement : String) : String?
        return nil unless target
        location = call.location
        end_location = call.end_location
        name_location = target.name_location
        return nil unless location && end_location && name_location
        line = location.line_number
        return nil unless name_location.line_number == line && end_location.line_number == line
        start_col = name_location.column_number
        end_col = end_location.column_number
        return nil unless start_col >= 1 && end_col >= start_col && end_col <= line_text.size
        span = line_text[start_col - 1, end_col - start_col + 1]
        return nil unless span == "sort.#{call.name}"
        tail = line_text[end_col..]? || ""
        line_text[0, start_col - 1] + replacement + tail
      end

      private def target_of(call : Crystal::Call) : Crystal::Call?
        call.obj.as?(Crystal::Call)
      end

      # # If node is `sort.first` or `sort.last`, return the outer call node.
      private def sort_first_or_last_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "first" || node.name == "last"
        return nil unless node.args.empty?
        return nil unless (target = node.obj).is_a?(Crystal::Call)
        return nil unless target.name == "sort"
        return nil unless target.args.empty?
        return nil unless target.block.nil?
        node
      end

      Rule.all << self.new
    end
  end
end
