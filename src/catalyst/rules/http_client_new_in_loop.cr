module Catalyst
  module Rules
    # # CAT-054: `HTTP::Client.new` inside a loop constructs a client and
    # # connection per iteration instead of reusing one or using a pool.
    ##
    # # Unclosed loop clients are left to CAT-028: this rule reports loop
    # # construction when the client is properly closed (or uses the block
    # # form), so the same line never produces two findings.
    class HttpClientNewInLoop < Rule
      include LoopTracking

      # # Source lines and method ranges used only to recognize a client
      # # that CAT-028 already reports as an unclosed leak.
      @source_lines = [] of String
      @methods = {} of Int32 => MethodIndex::MethodInfo

      def id : String
        "CAT-054"
      end

      def severity : String
        "warning"
      end

      def description : String
        "HTTP::Client.new inside a loop creates a new client per iteration"
      end

      def setup(file_path : String, source : String) : Nil
        super
        @source_lines = source.lines
        @methods = MethodIndex.index_methods(source)
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        track_enter(node)
        call = client_new_call(node)
        return [] of Result unless call
        return [] of Result unless in_loop?
        return [] of Result if leak_owned_by_cat028?(call)

        [Result.new(
          rule_id: id,
          severity: severity,
          message: message,
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Reuse one `HTTP::Client` across iterations or use a connection pool",
          confidence: "medium",
        )]
      end

      def end_visit(node : Crystal::ASTNode) : Nil
        track_leave(node)
      end

      private def message : String
        "`HTTP::Client.new` inside a loop creates a new client and connection per iteration"
      end

      private def client_new_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "new"

        target = node.obj
        return nil unless target.is_a?(Crystal::Path)
        return nil unless target.names == ["HTTP", "Client"]

        node
      end

      # # CAT-028 owns a blockless client that the enclosing method never
      # # closes; skipping it keeps one finding per lifecycle problem.
      private def leak_owned_by_cat028?(call : Crystal::Call) : Bool
        return false unless call.block.nil?
        line = call.location.try(&.line_number) || 0
        body = method_body(line)
        return false unless body
        !body.join('\n').matches?(/\bclose\b|\bat_exit\b|\bensure\b/)
      end

      private def method_body(line : Int32) : Array(String)?
        return nil if line <= 0 || line > @source_lines.size
        if method = MethodIndex.enclosing_method(@methods, line)
          return @source_lines[(method.begin - 1)..(method.end - 1)]
        end
        @source_lines[line..]
      end

      Rule.all << self.new
    end
  end
end
