module Catalyst
  module Rules
    # # Detects `includes?` calls on known arrays and suggests using a `Set`.
    ##
    # # `Array#includes?` is O(n) per call. When checking membership repeatedly
    # # (e.g. inside a loop), converting to a `Set` first makes each lookup O(1).
    # #
    # # Strict policy: only receivers proven to be arrays are flagged — array
    # # literals and variables assigned from array literals in the same file.
    # # Anything else (method params, call results, unknown variables) stays
    # # silent: without type information a `Set` suggestion may be actively
    # # wrong (e.g. the receiver is already a `Set`).
    # #
    # # Stays silent for `Range#includes?` (O(1) already — a `Set` would only
    # # add allocations) and for small array literals outside loops, where the
    # # conversion cost exceeds any lookup gain.
    class ArrayIncludeToSet < Rule
      include LoopTracking
      @loop_depth : Int32 = 0
      # # Local bindings per Def/Block, so same-named locals in two methods
      # # or a block argument shadowing an outer array are not confused.
      @scope = LocalScope.new

      def id : String
        "CAT-004"
      end

      def severity : String
        "warning"
      end

      def description : String
        "Use `Set` instead of `Array#include?` in loops"
      end

      def setup(file_path : String, source : String) : Nil
        super
        @scope = LocalScope.new
      end

      # # Check if node is an `includes?` call with exactly one argument.
      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        @scope.enter(node)
        @scope.assign(node)
        # Depth must be accurate for this node, so the loop opener is counted
        # before the check. Counting after left `includes?` inside a loop
        # looking like top-level code.
        track_enter(node)
        check_includes(node, context)
      end

      def end_visit(node : Crystal::ASTNode) : Nil
        track_leave(node)
        @scope.leave(node)
      end

      private def check_includes(node : Crystal::ASTNode, context : Context) : Array(Result)
        return [] of Result unless @loop_depth > 0
        call = includes_call(node)
        return [] of Result unless call
        return [build_result(call, context)] if array_receivers?(call)
        return [build_result(call, context)] if type_mode_array_receiver?(call, context)

        [] of Result
      end

      # # `X.includes?(y)` where `X` is provably an array and we are in a loop.
      ##
      # # Only receivers proven to be arrays are flagged: array literals and
      # # variables assigned from array literals in this file. Unknown
      # # receivers (params, call results, plain variables) stay silent —
      # # suggesting `Set` for something already O(1) (e.g. a `Set`) is worse
      # # than noise. Every non-array literal (Range with O(1) lookup,
      # # numbers, String substring search, ...) is out too.
      ##
      # # The suggestion is "convert before the loop", so it is only true
      # # when there is one. Reporting a one-shot lookup is what made this
      # # rule noisy on real projects: an `ARGV`-parsing branch is searched
      # # once and building a `Set` there only adds an allocation.
      private def includes_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "includes?"
        return nil unless node.args.size == 1
        return nil unless node.obj

        node
      end

      # # The receiver must be a provable array and the call must be in a loop.
      private def array_receivers?(call : Crystal::Call) : Bool
        receiver = call.obj
        return false unless receiver

        !array_receiver_size(unwrap(receiver)).nil?
      end

      # # Experimental type mode: ask the compiler for the receiver's type
      # # when same-file inference cannot tell an Array from a Set.
      private def type_mode_array_receiver?(call : Crystal::Call, context : Context) : Bool
        mode = context.type_mode
        return false unless mode
        receiver = call.obj
        return false unless receiver
        variable = receiver.as?(Crystal::Var)
        return false unless variable
        location = call.location
        return false unless location

        type = mode.type_of(context.file, location.line_number, location.column_number, variable.name)
        array_type?(type)
      end

      private def array_type?(type : String?) : Bool
        return false unless type
        type == "Array" || type.starts_with?("Array(")
      end

      private def build_result(call : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Use `Set` instead of `Array#include?` in loops",
          file: context.file,
          line: call.location.try(&.line_number) || 0,
          column: call.name_location.try(&.column_number) || 0,
          suggestion: "Convert the array to a `Set` before the loop: `ary.to_set`",
          confidence: "medium",
        )
      end

      # # Array size if receiver is proven to be an array, else nil.
      # # Named literals (`Set{...}` parses as `ArrayLiteral` with a name)
      # # are not arrays.
      private def array_receiver_size(node : Crystal::ASTNode) : Int32?
        if node.is_a?(Crystal::ArrayLiteral)
          plain_array_size(node)
        elsif binding = @scope.binding_for(node)
          array_literal_size(binding.value)
        end
      end

      # # Size when `value` is an array literal, else nil.
      private def array_literal_size(value : Crystal::ASTNode) : Int32?
        literal = unwrap(value)
        literal.is_a?(Crystal::ArrayLiteral) ? plain_array_size(literal) : nil
      end

      # # Size of an unnamed array literal (`Array{...}` counts), else nil.
      private def plain_array_size(literal : Crystal::ArrayLiteral) : Int32?
        name = literal.name
        if name.nil? || (name.is_a?(Crystal::Path) && name.names == ["Array"])
          literal.elements.size
        end
      end

      # # Strip grouping parentheses: `(1..5)` parses as Expressions.
      private def unwrap(node : Crystal::ASTNode) : Crystal::ASTNode
        if node.is_a?(Crystal::Expressions) && node.expressions.size == 1
          node.expressions.first
        else
          node
        end
      end

      Rule.all << self.new
    end
  end
end
