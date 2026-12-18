module Catalyst
  module Rules
    class SleepZeroToYield < Rule
      def id : String
        "CAT-042"
      end

      def severity : String
        "info"
      end

      def description : String
        "Use `Fiber.yield` instead of `sleep(0)` (both yield the scheduler; `sleep(0)` goes through the event loop)"
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = sleep_zero_call(node)
        return [] of Result unless call

        [sleep_result(call, context)]
      end

      private def sleep_zero_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "sleep"
        return nil unless node.args.size == 1
        arg = node.args.first
        return nil unless arg.is_a?(Crystal::NumberLiteral)
        return nil unless arg.value == "0"

        node
      end

      private def sleep_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `Fiber.yield` instead of `sleep(0)`",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Replace `sleep(0)` with `Fiber.yield`",
          confidence: "medium",
        )
      end

      Rule.all << self.new
    end
  end
end
