module Catalyst
  module Rules
    # # CAT-057: a broad `rescue` whose body neither logs nor propagates the
    # # error. Partial failures disappear and callers see a silent success
    # # with missing data.
    class SwallowedRescue < Rule
      LOUD_METHODS = {
        "raise", "throw", "warn", "error", "info", "debug", "fatal",
        "puts", "print", "pp", "abort", "exit",
      }

      def id : String
        "CAT-057"
      end

      def severity : String
        "info"
      end

      def enabled_by_default? : Bool
        false
      end

      def confidence : String
        "low"
      end

      def description : String
        "Rescue swallows an exception without logging or propagating — partial failure becomes invisible"
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        handler = node.as?(Crystal::ExceptionHandler)
        return [] of Result unless handler
        (handler.rescues || [] of Crystal::Rescue).compact_map do |rescue_node|
          next unless broad_rescue?(rescue_node)
          next unless silent_body?(rescue_node.body)
          [build_result(rescue_node, handler, context)]
        end.flatten
      end

      private def broad_rescue?(rescue_node : Crystal::Rescue) : Bool
        types = rescue_node.types
        return true if types.nil? || types.empty?
        types.any? do |type|
          type.is_a?(Crystal::Path) && (type.names == ["Exception"] || type.to_s == "Exception")
        end
      end

      private def silent_body?(body : Crystal::ASTNode?) : Bool
        return true if body.nil? || body.is_a?(Crystal::NilLiteral) || body.is_a?(Crystal::Nop)
        finder = LoudFinder.new
        body.accept(finder)
        !finder.found?
      end

      private def build_result(rescue_node : Crystal::Rescue, handler : Crystal::ExceptionHandler, context : Context) : Result
        location = rescue_node.location || handler.location
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Rescue swallows an exception silently",
          file: context.file,
          line: location.try(&.line_number) || 0,
          column: location.try(&.column_number) || 0,
          suggestion: "Log the error or propagate it (`Log.warn { ex.message }` / re-raise)",
          confidence: confidence,
        )
      end

      # # Finds a call that reports or propagates the failure. A call such as
      # # `ch.send(nil)` is not loud and stays silent.
      private class LoudFinder < Crystal::Visitor
        getter? found : Bool = false

        def visit(node : Crystal::ASTNode) : Bool
          true
        end

        def visit(node : Crystal::Call) : Bool
          if LOUD_METHODS.includes?(node.name) || log_receiver?(node.obj)
            @found = true
          end
          true
        end

        private def log_receiver?(node : Crystal::ASTNode?) : Bool
          path = node.as?(Crystal::Path)
          return false unless path
          path.names.first? == "Log"
        end
      end

      Rule.all << self.new
    end
  end
end
