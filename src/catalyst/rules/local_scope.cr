# Tracks local bindings while a rule walks the AST, without a second parse
# or full dataflow. A `Def` starts a fresh scope; a `Block` can shadow names
# through its arguments. Assignments record their value node so rules such as
# CAT-004 can ask "what was this local last assigned here?".
#
# This is deliberately local: parameters, call results and other files are
# unknown. A missing binding means "not proven", not "nil".
module Catalyst
  class LocalScope
    record Binding,
      value : Crystal::ASTNode,
      line : Int32,
      column : Int32

    private class Frame
      getter key : Tuple(Int32, Int32)?
      getter args : Set(String)
      getter bindings = {} of String => Binding
      getter? def_scope : Bool

      def initialize(@key : Tuple(Int32, Int32)?, @args : Set(String), @def_scope : Bool)
      end
    end

    @frames = [] of Frame

    def initialize
      @frames = [Frame.new({0, 0}, Set(String).new, true)]
    end

    # # Start a Def or Block frame. Call before checking the node's children.
    def enter(node : Crystal::ASTNode) : Nil
      case node
      when Crystal::Def
        @frames << Frame.new(def_key(node), parameter_names(node), true)
      when Crystal::Block
        @frames << Frame.new(nil, block_argument_names(node), false)
      end
    end

    # # Close the frame opened by `enter` for the same node.
    def leave(node : Crystal::ASTNode) : Nil
      case node
      when Crystal::Def, Crystal::Block
        @frames.pop if @frames.size > 1
      end
    end

    # # Record an assignment in the scope that owns its target: the nearest
    # # block argument with that name, otherwise the nearest Def/top level.
    def assign(node : Crystal::ASTNode) : Nil
      parts = assignment_parts(node)
      return unless parts

      target, value = parts
      name = binding_name(target)
      return unless name

      frame = target_frame(name)
      location = value.location
      frame.bindings[name] = Binding.new(
        value,
        location.try(&.line_number) || 0,
        location.try(&.column_number) || 0,
      )
    end

    # # Latest visible binding for a Var/InstanceVar/ClassVar, or nil when
    # # the name is a parameter/block argument with no assignment in this
    # # scope. nil is "unknown", not "empty".
    def binding_for(node : Crystal::ASTNode?) : Binding?
      name = binding_name(node)
      return nil unless name

      @frames.reverse_each do |frame|
        if binding = frame.bindings[name]?
          return binding
        end
        return nil if frame.args.includes?(name)
      end
      nil
    end

    private def assignment_parts(node : Crystal::ASTNode) : {Crystal::ASTNode, Crystal::ASTNode}?
      case node
      when Crystal::Assign   then {node.target, node.value}
      when Crystal::OpAssign then {node.target, node.value}
      end
    end

    private def target_frame(name : String) : Frame
      @frames.reverse_each do |frame|
        return frame if frame.args.includes?(name)
      end
      @frames.reverse_each do |frame|
        return frame if frame.def_scope?
      end
      @frames.first
    end

    private def binding_name(node : Crystal::ASTNode?) : String?
      case node
      when Crystal::Var, Crystal::InstanceVar, Crystal::ClassVar
        node.name
      end
    end

    private def def_key(node : Crystal::Def) : Tuple(Int32, Int32)?
      location = node.location
      return nil unless location
      {location.line_number, location.column_number}
    end

    private def parameter_names(node : Crystal::Def) : Set(String)
      names = Set(String).new
      node.args.each { |argument| names << argument.name }
      if block_arg = node.block_arg
        names << block_arg.name
      end
      names
    end

    private def block_argument_names(node : Crystal::Block) : Set(String)
      names = Set(String).new
      node.args.each { |argument| names << argument.name }
      names
    end
  end
end
