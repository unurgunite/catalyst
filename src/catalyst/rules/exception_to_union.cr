module Catalyst
  module Rules
    class ExceptionToUnion < Rule
      GENERIC_CLASSES = {"Exception", "RuntimeError", "StandardError"}

      @inside_def : Bool = false
      # # Bang methods (`validate!`, `fetch!`) raise by naming contract —
      # # flagging them contradicts Crystal idiom, so they stay silent.
      # # `initialize` is silent too: a union return would break the
      # # constructor contract.
      @skip_def : Bool = false
      @ignore_classes = Set(String).new
      @rescued_here = Set(String).new

      def id : String
        "CAT-045"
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
        "Raise Exception for expected failure, consider returning Union(T, Nil)"
      end

      def configure(params : Hash(String, YAML::Any)) : Nil
        if raw = params["ignore_classes"]?
          @ignore_classes = raw.as_a?.try(&.compact_map(&.as_s?)).try(&.to_set) || @ignore_classes
        end
      end

      def setup(file_path : String, source : String) : Nil
        super
        @inside_def = false
        @skip_def = false
        @rescued_here = RescueFinder.names(source)
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        track_def(node)
        call = raise_call(node)
        return [] of Result unless call
        return [] of Result unless report?(call, context)

        [raise_result(call, context)]
      end

      def end_visit(node : Crystal::ASTNode) : Nil
        if node.is_a?(Crystal::Def)
          @inside_def = false
          @skip_def = false
        end
      end

      private def track_def(node : Crystal::ASTNode) : Nil
        return unless node.is_a?(Crystal::Def)
        @inside_def = true
        @skip_def = node.name.ends_with?("!") || node.name == "initialize"
      end

      private def raise_call(node : Crystal::ASTNode) : Crystal::Call?
        return nil if !@inside_def || @skip_def
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "raise" && node.args.size >= 1

        node
      end

      # # Flag generic raises and typed errors that no rescue clause catches.
      # # A typed error rescued in this file (or, with `--project`, anywhere
      # # in the indexed files) is control flow, not a bug.
      private def report?(node : Crystal::Call, context : Context) : Bool
        argument = node.args.first
        return true if generic_literal?(argument)
        klass = raised_class(argument)
        return false unless klass
        short = klass.split("::").last
        return true if GENERIC_CLASSES.includes?(short)
        return false if @ignore_classes.includes?(short) || @ignore_classes.includes?(klass)
        return false if rescued?(klass, short, context)
        true
      end

      private def generic_literal?(arg : Crystal::ASTNode) : Bool
        arg.is_a?(Crystal::StringLiteral) || arg.is_a?(Crystal::StringInterpolation)
      end

      private def raised_class(arg : Crystal::ASTNode) : String?
        path = arg.as?(Crystal::Path)
        return path.names.join("::") if path
        call = arg.as?(Crystal::Call)
        return nil unless call && call.name == "new"
        obj = call.obj.as?(Crystal::Path)
        obj.try(&.names.join("::"))
      end

      private def rescued?(klass : String, short : String, context : Context) : Bool
        return true if @rescued_here.any? do |rescued|
                         rescued == klass || rescued.split("::").last == short
                       end
        context.project_index.try(&.rescues?(klass)) || false
      end

      private def raise_result(node : Crystal::Call, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Raise Exception for expected failure, consider returning a Union(T, Nil) type",
          file: context.file,
          line: node.location.try(&.line_number) || 0,
          column: node.location.try(&.column_number) || 0,
          suggestion: "Replace with returning nil and use Union(SuccessType, Nil) return type",
          confidence: confidence
        )
      end

      # # Collects the names of exception classes caught by `rescue` in one
      # # source file, without waiting for visitation order.
      private class RescueFinder < Crystal::Visitor
        getter names = Set(String).new

        def self.names(source : String) : Set(String)
          finder = new
          Crystal::Parser.parse(source).accept(finder)
          finder.names
        rescue Crystal::SyntaxException
          Set(String).new
        end

        def visit(node : Crystal::ASTNode) : Bool
          true
        end

        def visit(node : Crystal::Rescue) : Bool
          (node.types || [] of Crystal::ASTNode).each do |type|
            @names << type.to_s
          end
          true
        end
      end

      Rule.all << self.new
    end
  end
end
