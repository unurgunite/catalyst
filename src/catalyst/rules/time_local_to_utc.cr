module Catalyst
  module Rules
    # # Detects `Time.local(...)` and suggests `Time.utc(...)`.
    ##
    # # `Time.local` creates time in local timezone (slower due to timezone
    # # conversion). `Time.utc` creates in UTC (faster, no conversion needed).
    # # Use `Time.utc` when local timezone is not required.
    class TimeLocalToUtc < Rule
      def id : String
        "CAT-017"
      end

      def severity : String
        "info"
      end

      # # Heuristic and noisy: opt-in only (`--rules #{rid}` or config
      # # `rules: {#{rid}: {enabled: true}}`).
      def enabled_by_default? : Bool
        false
      end

      def description : String
        "Use `Time.utc` instead of `Time.local` when local timezone is not required"
      end

      # NOTE: deliberately NOT auto-fixable. The replacement changes program
      # semantics (timezone), and a line-based `gsub` would also rewrite
      # comments and string literals on the same line. Finding only.
      def auto_fixable? : Bool
        false
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = time_local_call(node)
        return [] of Result unless call

        [time_result(call, context)]
      end

      private def time_local_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "local"
        obj = node.obj.as?(Crystal::Path)
        return nil unless obj && obj.names == ["Time"]

        node
      end

      private def time_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `Time.utc` instead of `Time.local` when local timezone is not required",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Replace `Time.local(...)` with `Time.utc(...)`",
          confidence: "medium",
        )
      end

      Rule.all << self.new
    end
  end
end
