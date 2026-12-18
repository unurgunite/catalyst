# Syntax-only recognition of retry loops and retrying methods.
#
# A retry loop is a loop whose body contains a rescue clause and a `sleep`
# call (the usual backoff shape). This is deliberately narrow: a loop with
# either half alone is not treated as a retry loop.
module Catalyst
  module RetryShape
    LOOP_BLOCK_METHODS = {"times", "upto", "downto", "step", "loop"}

    def self.retrying_def?(node : Crystal::Def) : Bool
      walker = RetryWalker.new
      node.body.accept(walker)
      walker.found?
    end

    def self.retrying_loop?(node : Crystal::ASTNode) : Bool
      return false unless loop_opener?(node)

      walker = LoopShapeWalker.new
      node.accept(walker)
      walker.retrying?
    end

    def self.retrying_names(ast : Crystal::ASTNode) : Set(String)
      finder = DefFinder.new
      ast.accept(finder)
      finder.names
    end

    def self.loop_opener?(node : Crystal::ASTNode) : Bool
      case node
      when Crystal::While, Crystal::Until
        true
      when Crystal::Block
        call = node.call
        call.is_a?(Crystal::Call) && LOOP_BLOCK_METHODS.includes?(call.name)
      else
        false
      end
    end

    private class LoopShapeWalker < Crystal::Visitor
      getter? rescue_seen = false
      getter? sleep_seen = false

      def retrying? : Bool
        @rescue_seen && @sleep_seen
      end

      def visit(node : Crystal::ASTNode)
        if node.is_a?(Crystal::Rescue)
          @rescue_seen = true
        elsif node.is_a?(Crystal::Call) && node.name == "sleep"
          @sleep_seen = true
        end
        true
      end
    end

    private class RetryWalker < Crystal::Visitor
      @found = false

      def found? : Bool
        @found
      end

      def visit(node : Crystal::ASTNode)
        return false if @found
        @found = true if RetryShape.loop_opener?(node) && RetryShape.retrying_loop?(node)
        !@found
      end
    end

    private class DefFinder < Crystal::Visitor
      getter names = Set(String).new

      def visit(node : Crystal::ASTNode)
        if node.is_a?(Crystal::Def) && RetryShape.retrying_def?(node)
          @names << node.name
        end
        true
      end
    end
  end
end
