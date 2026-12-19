module Catalyst
  module Rules
    # # CAT-059: a getter/property, constant or private method declared in the
    # # project but never referenced anywhere. Project-wide and opt-in because
    # # reflection, public APIs and macro-generated usages are invisible to the
    # # syntax index.
    class UnusedDeclaration < Rule
      TRACKED_KINDS = {"getter", "getter?", "property", "setter", "constant", "private method"}
      METHOD_NAME   = /\A[a-zA-Z_][a-zA-Z0-9_]*[?!]?\z/

      @ignore_names = Set(String).new
      @emitted = false

      def id : String
        "CAT-059"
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
        "Declaration is never referenced in the project — dead config knob, constant, or method"
      end

      def configure(params : Hash(String, YAML::Any)) : Nil
        if raw = params["ignore_names"]?
          @ignore_names = raw.as_a?.try(&.compact_map(&.as_s?)).try(&.to_set) || @ignore_names
        end
      end

      def setup(file_path : String, source : String) : Nil
        super
        @emitted = false
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        return [] of Result if @emitted
        @emitted = true
        index = context.project_index
        return [] of Result unless index
        index.declarations.compact_map do |declaration|
          next unless same_file?(declaration.file, context.file)
          next unless unused?(index, declaration)
          build_result(declaration, context)
        end
      end

      private def same_file?(one : String, two : String) : Bool
        one.gsub("\\", "/") == two.gsub("\\", "/")
      end

      private def unused?(index : ProjectIndex, declaration : ProjectIndex::Declaration) : Bool
        return false unless TRACKED_KINDS.includes?(declaration.kind)
        return false if ignored?(declaration)
        return false if index.referenced?(declaration.name)
        true
      end

      private def ignored?(declaration : ProjectIndex::Declaration) : Bool
        name = declaration.name
        short = name.split("::").last
        return true if @ignore_names.includes?(name) || @ignore_names.includes?(short)
        return true if name.starts_with?("_") || name == "initialize"
        declaration.kind == "private method" && !METHOD_NAME.matches?(name)
      end

      private def build_result(declaration : ProjectIndex::Declaration, context : Context) : Result
        Result.new(
          rule_id: id,
          severity: severity,
          message: "Unused #{declaration.kind} `#{declaration.name}` — declared in #{declaration.file}:#{declaration.line} but never referenced",
          file: context.file,
          line: declaration.line,
          column: declaration.column,
          suggestion: "Wire it into the code path or delete it",
          confidence: confidence,
        )
      end

      Rule.all << self.new
    end
  end
end
