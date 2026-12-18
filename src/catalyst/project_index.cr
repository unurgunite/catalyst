# Minimal project-wide index for cross-file analysis (spike).
#
# It deliberately stays at the syntax level: files, raw and resolved
# `require` edges, type/method/constant declarations and syntactic `Path`
# references. No Crystal type semantics are attempted. Unreadable or
# unparsable files are skipped so an incomplete project degrades to
# per-file behavior instead of failing the whole run.
module Catalyst
  class ProjectIndex
    record MethodDef, name : String, owner : String, takes_block : Bool, file : String

    getter files : Array(String)
    # Raw require strings per file, including stdlib/external requires.
    getter requires = {} of String => Array(String)
    # Local relative requires resolved to project files.
    getter require_edges = {} of String => Array(String)
    # Fully qualified type name => files that declare it.
    getter types = {} of String => Set(String)
    # Constant name => files that assign it.
    getter constants = {} of String => Set(String)
    # Every `def` seen, including its owner type (empty for top level).
    getter methods = [] of MethodDef
    # Owner type (or "" for top level) => block-taking method names.
    getter blocks_by_owner = {} of String => Set(String)
    # Syntactic `Path` references: name => files that mention it.
    getter references = {} of String => Set(String)
    # Files that could not be read or parsed; they are simply absent.
    getter skipped = [] of String
    # Parsed ASTs, reused by the runner so project mode parses each file once.
    getter asts = {} of String => Crystal::ASTNode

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

    def ast_for(file : String) : Crystal::ASTNode?
      @asts[file]?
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

    # # Index one file, recording it as skipped on any read/parse failure.
    protected def index_file(file : String, by_absolute : Hash(String, String)) : Nil
      source = File.read(file)
      ast = Crystal::Parser.new(source).parse
      @asts[file] = ast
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
      collector.methods.each do |method|
        @methods << MethodDef.new(method.name, method.owner, method.takes_block, file)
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
        @methods << MethodDef.new(node.name, owner, !node.block_arg.nil?, @file)
        true
      end

      def visit(node : Crystal::Assign)
        target = node.target
        if target.is_a?(Crystal::Path)
          @constants << target.to_s
        end
        true
      end

      def visit(node : Crystal::Path)
        @references << node.to_s
        true
      end

      def end_visit(node : Crystal::ModuleDef)
        @scope.pop
      end

      def end_visit(node : Crystal::ClassDef)
        @scope.pop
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
