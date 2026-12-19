module Catalyst
  module Rules
    # # CAT-056: an external process started from inside `map`/`each` runs
    # # serially for every element. The process may be called directly or
    # # through a helper defined in the same file.
    class SerialProcessInMap < Rule
      MAP_METHODS = {"map", "each", "each_with_index", "flat_map", "select", "reject"}

      @map_depth = 0
      @spawn_depth = 0
      @process_defs = Set(String).new

      def id : String
        "CAT-056"
      end

      def severity : String
        "info"
      end

      def confidence : String
        "low"
      end

      def description : String
        "External process executed serially inside map/each — consider bounded parallel execution"
      end

      def setup(file_path : String, source : String) : Nil
        super
        @map_depth = 0
        @spawn_depth = 0
        @process_defs = process_defs(source)
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        track_enter(node)
        return [] of Result unless @map_depth > 0 && @spawn_depth == 0
        call = node.as?(Crystal::Call)
        return [] of Result unless call && process_call?(call)

        [build_result(call, context)]
      end

      def end_visit(node : Crystal::ASTNode) : Nil
        return unless node.is_a?(Crystal::Block)
        call = node.call.as?(Crystal::Call)
        return unless call
        if MAP_METHODS.includes?(call.name)
          @map_depth -= 1
        elsif call.name == "spawn"
          @spawn_depth -= 1
        end
      end

      private def process_defs(source : String) : Set(String)
        return Set(String).new unless source.includes?("Process") || source.includes?("system")
        finder = ProcessDefFinder.new
        Crystal::Parser.parse(source).accept(finder)
        finder.defs
      rescue Crystal::SyntaxException
        Set(String).new
      end

      private def track_enter(node : Crystal::ASTNode) : Nil
        return unless node.is_a?(Crystal::Block)
        call = node.call.as?(Crystal::Call)
        return unless call
        if MAP_METHODS.includes?(call.name)
          @map_depth += 1
        elsif call.name == "spawn"
          @spawn_depth += 1
        end
      end

      private def process_call?(call : Crystal::Call) : Bool
        return true if call.obj.nil? && @process_defs.includes?(call.name)
        return true if call.name == "system" && call.obj.nil?
        return false unless call.name == "run" || call.name == "new"
        obj = call.obj.as?(Crystal::Path)
        obj ? obj.names == ["Process"] : false
      end

      private def build_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "External process inside `map`/`each` runs serially for every element",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Run conversions with a bounded worker pool (spawn + semaphore) or batch the command",
          confidence: confidence,
        )
      end

      # # Defs in this file whose body reaches `Process.run`/`Process.new` or
      # # a bare `system` call.
      private class ProcessDefFinder < Crystal::Visitor
        getter defs = Set(String).new

        def visit(node : Crystal::ASTNode) : Bool
          true
        end

        def visit(node : Crystal::Def) : Bool
          walker = ProcessCallFinder.new
          node.body.accept(walker)
          @defs << node.name if walker.found?
          true
        end
      end

      private class ProcessCallFinder < Crystal::Visitor
        getter? found : Bool = false

        def visit(node : Crystal::ASTNode) : Bool
          true
        end

        def visit(node : Crystal::Call) : Bool
          if node.name == "system" && node.obj.nil?
            @found = true
          elsif node.name == "run" || node.name == "new"
            obj = node.obj.as?(Crystal::Path)
            @found = true if obj && obj.names == ["Process"]
          end
          true
        end
      end

      Rule.all << self.new
    end
  end
end
