module Catalyst
  module Rules
    class FiberNewToSpawn < Rule
      def id : String
        "CAT-050"
      end

      def severity : String
        "info"
      end

      def description : String
        "Use `spawn` instead of `Fiber.new { ... }.resume` (`resume` runs now, `spawn` enqueues — equivalent for a fresh fiber)"
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = fiber_resume_call(node)
        return [] of Result unless call

        [fiber_result(call, context)]
      end

      private def fiber_resume_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "resume"
        obj = node.obj.as?(Crystal::Call)
        return nil unless obj && obj.name == "new"
        inner = obj.obj.as?(Crystal::Path)
        return nil unless inner && inner.names == ["Fiber"]

        node
      end

      private def fiber_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `spawn` instead of `Fiber.new { ... }.resume`",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Replace `Fiber.new { ... }.resume` with `spawn { ... }`",
          confidence: "medium",
        )
      end

      Rule.all << self.new
    end
  end
end
