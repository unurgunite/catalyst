# Minimal project-wide index for cross-file analysis (spike).
#
# It deliberately stays at the syntax level: files, raw and resolved
# `require` edges, type/method/constant declarations and syntactic `Path`
# references. No Crystal type semantics are attempted. Unreadable or
# unparsable files are skipped so an incomplete project degrades to
# per-file behavior instead of failing the whole run.
module Catalyst
  class ProjectIndex
    record MethodDef, name : String, owner : String, takes_block : Bool, file : String, retrying : Bool = false
    # # A project-visible declaration that CAT-059 can check for usages:
    # # getters/properties, constants and private methods.
    record Declaration, kind : String, name : String, file : String, line : Int32, column : Int32

    getter files : Array(String)
    # Raw require strings per file, including stdlib/external requires.
    getter requires = {} of String => Array(String)
    # Local relative requires resolved to project files.
    getter require_edges = {} of String => Array(String)
    # Fully qualified type name => files that declare it.
    getter types = {} of String => Set(String)
    # Constant name => files that assign it.
    getter constants = {} of String => Set(String)
    # Getter/property/constant/private-method declarations.
    getter declarations = [] of Declaration
    # Any name mentioned as a call, ivar, or path (normalized for fields).
    getter refs = {} of String => Set(String)
    # Every `def` seen, including its owner type (empty for top level).
    getter methods = [] of MethodDef
    # Owner type (or "" for top level) => block-taking method names.
    getter blocks_by_owner = {} of String => Set(String)
    # Syntactic `Path` references: name => files that mention it.
    getter references = {} of String => Set(String)
    # Type names caught by a `rescue` clause anywhere in the indexed files.
    getter rescued_types = {} of String => Set(String)
    # Files that could not be read or parsed; they are simply absent.
    getter skipped = [] of String

    def initialize(@files : Array(String))
    end

    def self.build(files : Array(String)) : ProjectIndex
      index = new([] of String)
      queue = [] of String
      by_absolute = index.seed_queue(files, queue)
      index.drain(queue, by_absolute)
      index
    end

    protected def seed_queue(files : Array(String), queue : Array(String)) : Hash(String, String)
      by_absolute = {} of String => String
      files.each do |file|
        abs = File.expand_path(file)
        next if by_absolute.has_key?(abs)
        by_absolute[abs] = file
        queue << file
      end
      by_absolute
    end

    protected def drain(queue : Array(String), by_absolute : Hash(String, String)) : Nil
      cursor = 0
      while cursor < queue.size
        file = queue[cursor]
        cursor += 1
        @files << file
        index_file(file, by_absolute)
        enqueue_requires(file, queue, by_absolute)
      end
    end

    private def enqueue_requires(file : String, queue : Array(String), by_absolute : Hash(String, String)) : Nil
      (@require_edges[file]? || [] of String).each do |edge|
        abs = File.expand_path(edge)
        next if by_absolute.has_key?(abs)
        by_absolute[abs] = edge
        queue << edge
      end
    end

    def declared_type?(name : String) : Bool
      @types.has_key?(name) || @types.has_key?(name.lchop("::"))
    end

    # # True when `owner` (or any owner for nil) declares `method_name`
    # # with a block argument somewhere in the indexed files.
    def takes_block?(method_name : String, owner : String?) : Bool
      @blocks_by_owner.any? do |declaring_owner, names|
        next false unless names.includes?(method_name)
        owner.nil? || declaring_owner == owner
      end
    end

    # # True when a declaration name is referenced by a call, ivar or path.
    def referenced?(name : String) : Bool
      candidates = [name, name.lchop("::"), name.split("::").last]
      candidates.any? { |candidate| @refs.has_key?(candidate) }
    end

    # # True when a rescued type is mentioned by short or full name in any
    # # indexed file (also true for an indexed file that rescues it locally).
    def rescues?(name : String) : Bool
      target = name.lchop("::")
      short = target.split("::").last
      @rescued_types.any? do |rescued, files|
        !files.empty? && (rescued == target || rescued.split("::").last == short)
      end
    end

    # # Index one file, recording it as skipped on any read/parse failure.
    protected def index_file(file : String, by_absolute : Hash(String, String)) : Nil
      source = File.read(file)
      ast = Crystal::Parser.new(source).parse
      collector = Collector.new(file, by_absolute)
      ast.accept(collector)
      merge_collector(file, collector)
    rescue Crystal::SyntaxException | File::Error | IO::Error
      @skipped << file
    end

    private def merge_collector(file : String, collector : Collector) : Nil
      collector.requires.each { |req| (@requires[file] ||= [] of String) << req }
      collector.require_edges.each { |edge| (@require_edges[file] ||= [] of String) << edge }
      collector.types.each { |name| add(@types, name, file) }
      collector.constants.each { |name| add(@constants, name, file) }
      collector.references.each { |name| add(@references, name, file) }
      collector.refs.each { |name| add(@refs, name, file) }
      collector.declarations.each { |declaration| @declarations << declaration }
      collector.rescued_types.each { |name| add(@rescued_types, name, file) }
      collector.methods.each do |method|
        @methods << MethodDef.new(method.name, method.owner, method.takes_block, file, method.retrying)
        if method.takes_block
          (@blocks_by_owner[method.owner] ||= Set(String).new) << method.name
        end
      end
    end

    private def add(map : Hash(String, Set(String)), name : String, file : String) : Nil
      (map[name] ||= Set(String).new) << file
    end

    # # Syntax-only collector for one parsed file.
    private class Collector < Crystal::Visitor
      getter requires = [] of String
      getter require_edges = [] of String
      getter types = Set(String).new
      getter constants = Set(String).new
      getter methods = [] of MethodDef
      getter references = Set(String).new
      getter declarations = [] of Declaration
      getter refs = Set(String).new
      @decl_targets = Set(UInt64).new
      @private_depth = 0
      getter rescued_types = Set(String).new

      def initialize(@file : String, @by_absolute : Hash(String, String))
        @scope = [] of String
      end

      def visit(node : Crystal::ASTNode)
        true
      end

      def visit(node : Crystal::Require)
        @requires << node.string
        if target = resolve_require(node.string)
          @require_edges << target
        end
        true
      end

      def visit(node : Crystal::ModuleDef)
        enter_type(node.name.to_s)
        true
      end

      def visit(node : Crystal::ClassDef)
        enter_type(node.name.to_s)
        true
      end

      def visit(node : Crystal::Def)
        owner = @scope.join("::")
        @methods << MethodDef.new(node.name, owner, !node.block_arg.nil?, @file, RetryShape.retrying_def?(node))
        record_private_def(node) if @private_depth > 0
        true
      end

      def visit(node : Crystal::Assign)
        target = node.target
        if target.is_a?(Crystal::Path)
          @constants << target.to_s
          @decl_targets << target.object_id
          record_declaration("constant", target.to_s, target.location)
        end
        true
      end

      def visit(node : Crystal::Call)
        record_accessor_declaration(node) if node.obj.nil?
        note_call(node.name)
        true
      end

      def visit(node : Crystal::InstanceVar)
        note_name(node.name.lchop("@").lchop("@"))
        true
      end

      def visit(node : Crystal::Path)
        @references << node.to_s
        unless @decl_targets.includes?(node.object_id)
          @refs << node.to_s
          @refs << node.names.last
        end
        true
      end

      def visit(node : Crystal::VisibilityModifier)
        @private_depth += 1 if node.modifier == Crystal::Visibility::Private
        true
      end

      def end_visit(node : Crystal::VisibilityModifier)
        @private_depth -= 1 if node.modifier == Crystal::Visibility::Private && @private_depth > 0
      end

      def visit(node : Crystal::Rescue)
        (node.types || [] of Crystal::ASTNode).each do |type|
          @rescued_types << type.to_s
        end
        true
      end

      def end_visit(node : Crystal::ModuleDef)
        @scope.pop
      end

      def end_visit(node : Crystal::ClassDef)
        @scope.pop
      end

      private def record_private_def(node : Crystal::Def) : Nil
        return if node.name == "initialize" || node.abstract?
        location = node.name_location || node.location
        @declarations << Declaration.new("private method", node.name, @file, location.try(&.line_number) || 0, location.try(&.column_number) || 0)
      end

      private def record_accessor_declaration(node : Crystal::Call) : Nil
        return unless {"getter", "getter?", "property", "setter"}.includes?(node.name)
        node.args.each do |argument|
          name = accessor_name(argument)
          next unless name
          location = argument.location || node.location
          @declarations << Declaration.new(node.name, name, @file, location.try(&.line_number) || 0, location.try(&.column_number) || 0)
        end
      end

      private def accessor_name(argument : Crystal::ASTNode) : String?
        if argument.is_a?(Crystal::TypeDeclaration)
          var = argument.var
          var.is_a?(Crystal::Var) ? var.name : nil
        elsif argument.is_a?(Crystal::SymbolLiteral)
          argument.value
        elsif argument.is_a?(Crystal::Call)
          argument.name
        end
      end

      private def record_declaration(kind : String, name : String, location : Crystal::Location?) : Nil
        @declarations << Declaration.new(kind, name, @file, location.try(&.line_number) || 0, location.try(&.column_number) || 0)
      end

      private def note_call(name : String) : Nil
        @refs << name
        stripped = name.chomp("=").chomp("?").chomp("!")
        @refs << stripped unless stripped.empty?
      end

      private def note_name(name : String) : Nil
        @refs << name unless name.empty?
      end

      private def enter_type(name : String) : Nil
        full = (@scope + [name]).join("::")
        @scope.push(name)
        @types << full
      end

      private def resolve_require(req : String) : String?
        return nil unless req.starts_with?(".")
        candidate = File.expand_path(req, File.dirname(@file))
        candidate += ".cr" unless candidate.ends_with?(".cr")
        return nil unless File.file?(candidate)
        @by_absolute[candidate]? || candidate
      end
    end
  end
end
