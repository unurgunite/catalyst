module Catalyst
  module Rules
    # # CAT-058: classifying an exception by matching its message text instead
    # # of rescuing its type. The receiver can be `ex.message` directly or a
    # # local variable assigned from it (`msg = ex.message`).
    class ExceptionMessageMatch < Rule
      MATCH_METHODS = {"includes?", "matches?", "starts_with?", "ends_with?", "=~", "match"}

      @scope = LocalScope.new

      def id : String
        "CAT-058"
      end

      def severity : String
        "warning"
      end

      def description : String
        "Matching exception text (`ex.message.includes?`) instead of rescuing a typed exception"
      end

      def setup(file_path : String, source : String) : Nil
        super
        @scope = LocalScope.new
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        @scope.enter(node)
        @scope.assign(node)
        result = match_call(node, context)
        result ? [result] : [] of Result
      end

      def end_visit(node : Crystal::ASTNode) : Nil
        @scope.leave(node)
      end

      private def match_call(node : Crystal::ASTNode, context : Context) : Result?
        call = node.as?(Crystal::Call)
        return nil unless call
        return nil unless MATCH_METHODS.includes?(call.name)
        return nil unless message_receiver?(call.obj)

        Result.new(
          rule_id: id,
          severity: severity,
          message: "Exception classified by message text — use a typed rescue or error enum",
          file: context.file,
          line: call.name_location.try(&.line_number) || call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Rescue a typed exception (e.g. IO::TimeoutError) or return a typed reason enum",
          confidence: "medium",
        )
      end

      # # `ex.message` itself, or a local variable last assigned from it in
      # # this scope. Parameters and call results do not count.
      private def message_receiver?(node : Crystal::ASTNode?) : Bool
        return false unless node
        return true if message_call?(node)
        binding = @scope.binding_for(node)
        return false unless binding
        message_call?(binding.value)
      end

      private def message_call?(node : Crystal::ASTNode) : Bool
        call = node.as?(Crystal::Call)
        return false unless call
        call.name == "message" && !call.obj.nil? && call.args.empty?
      end

      Rule.all << self.new
    end
  end
end
