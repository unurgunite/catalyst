module Catalyst
  module Rules
    # # CAT-055: an unconditional fixed `sleep` on every loop iteration adds
    # # latency per item. Sleeping inside a rescue clause is treated as retry
    # # backoff and ignored.
    class FixedSleepInLoop < Rule
      include LoopTracking

      DURATION_METHODS = {
        "nanoseconds", "microseconds", "milliseconds", "seconds",
        "minutes", "hours", "days", "weeks",
      }

      @rescue_depth = 0

      def id : String
        "CAT-055"
      end

      def severity : String
        "info"
      end

      def enabled_by_default? : Bool
        false
      end

      def description : String
        "Fixed `sleep` on every loop iteration — verify it is intentional throttling, not per-item latency"
      end

      def setup(file_path : String, source : String) : Nil
        super
        @rescue_depth = 0
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        track_enter(node)
        @rescue_depth += 1 if node.is_a?(Crystal::Rescue)
        sleep_call = node.is_a?(Crystal::Call) ? sleep_call(node) : nil
        return [] of Result unless sleep_call
        return [] of Result unless in_loop? && @rescue_depth == 0

        [sleep_result(sleep_call, context)]
      end

      def end_visit(node : Crystal::ASTNode) : Nil
        @rescue_depth -= 1 if node.is_a?(Crystal::Rescue)
        track_leave(node)
      end

      # # `sleep 1`, `sleep PAUSE`, `sleep 500.milliseconds` — any argument
      # # that resolves statically (literal, var, const, or a numeric call
      # # such as `500.milliseconds`). `sleep retry_after.seconds` in a rescue
      # # is skipped by the rescue-depth guard above.
      private def sleep_call(call : Crystal::Call) : Crystal::Call?
        return nil unless call.name == "sleep"
        return nil unless call.args.size == 1
        return nil unless fixed_arg?(call.args.first)

        call
      end

      private def fixed_arg?(arg : Crystal::ASTNode?) : Bool
        return false unless arg
        case arg
        when Crystal::NumberLiteral, Crystal::Var, Crystal::Path
          true
        when Crystal::Call
          arg.args.empty? && DURATION_METHODS.includes?(arg.name) && fixed_arg?(arg.obj)
        else
          false
        end
      end

      private def sleep_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Fixed `sleep` inside a loop pauses on every iteration",
          file: context.file,
          line: call.location.try(&.line_number) || call.name_location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Remove the per-iteration pause or sleep only after retryable failures",
          confidence: "low",
        )
      end

      Rule.all << self.new
    end
  end
end
