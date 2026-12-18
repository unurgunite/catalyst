module Catalyst
  module Rules
    # # CAT-053: calling a retrying method from inside another retry loop
    # # multiplies the attempt count instead of keeping retries in one layer.
    ##
    # # Same-file mode recognizes retrying methods in the current file.
    # # `--project` also resolves retrying methods declared in other indexed
    # # files. A method retries when a loop in its body contains a rescue
    # # clause and a `sleep` backoff.
    class RetryAmplification < Rule
      TIMEOUT_ARGS = {"timeout", "deadline"}

      @retry_names = Set(String).new
      @project_checked = false
      @loop_marks = [] of Bool
      @retry_depth = 0
      @def_names = [] of String

      def id : String
        "CAT-053"
      end

      def severity : String
        "warning"
      end

      def description : String
        "Nested retry loop: calling a retrying method from a retry loop multiplies attempts"
      end

      def setup(file_path : String, source : String) : Nil
        @retry_names = same_file_retry_names(source)
        @project_checked = false
        @loop_marks.clear
        @retry_depth = 0
        @def_names.clear
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        load_project_retries(context)
        if node.is_a?(Crystal::Def)
          @def_names << node.name
          return [] of Result
        end
        track_loop_enter(node)
        call = retry_call(node)
        return [] of Result unless call

        [retry_result(call, context)]
      end

      def end_visit(node : Crystal::ASTNode) : Nil
        if node.is_a?(Crystal::Def)
          @def_names.pop?
          return
        end
        track_loop_leave(node)
      end

      private def same_file_retry_names(source : String) : Set(String)
        return Set(String).new unless source.includes?("rescue") && source.includes?("sleep")

        ast = Crystal::Parser.parse(source)
        RetryShape.retrying_names(ast)
      rescue Crystal::SyntaxException
        Set(String).new
      end

      private def load_project_retries(context : Context) : Nil
        return if @project_checked
        @project_checked = true
        index = context.project_index
        return unless index
        index.methods.each do |method_def|
          @retry_names << method_def.name if method_def.retrying
        end
      end

      private def track_loop_enter(node : Crystal::ASTNode) : Nil
        return unless RetryShape.loop_opener?(node)
        retrying = RetryShape.retrying_loop?(node)
        @loop_marks << retrying
        @retry_depth += 1 if retrying
      end

      private def track_loop_leave(node : Crystal::ASTNode) : Nil
        return unless RetryShape.loop_opener?(node)
        mark = @loop_marks.pop?
        @retry_depth -= 1 if mark
      end

      private def retry_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless @retry_depth > 0
        return nil unless @retry_names.includes?(node.name)
        return nil if @def_names.last? == node.name
        return nil if bounded?(node)

        node
      end

      private def bounded?(call : Crystal::Call) : Bool
        named = call.named_args
        return false unless named
        named.any? { |arg| TIMEOUT_ARGS.includes?(arg.name) }
      end

      private def retry_result(call : Crystal::Call, context : Context) : Result
        caller = @def_names.last? || "top level"
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Call to retrying method `#{call.name}` inside a retry loop of `#{caller}` — attempts multiply",
          file: context.file,
          line: call.name_location.try(&.line_number) || call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Keep retries in one layer and pass a deadline down instead of retrying at each level",
          confidence: "medium",
        )
      end

      Rule.all << self.new
    end
  end
end
