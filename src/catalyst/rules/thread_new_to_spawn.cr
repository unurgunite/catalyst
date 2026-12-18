module Catalyst
  module Rules
    class ThreadNewToSpawn < Rule
      def id : String
        "CAT-049"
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
        "Use `spawn` instead of `Thread.new` (only if a fiber, not a thread, is really needed)"
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        call = thread_new_call(node)
        return [] of Result unless call

        [thread_result(call, context)]
      end

      private def thread_new_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "new"
        obj = node.obj.as?(Crystal::Path)
        return nil unless obj && obj.names == ["Thread"]

        node
      end

      private def thread_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `spawn` instead of `Thread.new` (only if a fiber, not a thread, is really needed)",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Replace `Thread.new { ... }` with `spawn { ... }` only when OS-thread semantics (parallelism, blocking calls, thread-local state) are not required",
          confidence: "low",
        )
      end

      Rule.all << self.new
    end
  end
end
