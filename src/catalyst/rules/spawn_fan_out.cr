module Catalyst
  module Rules
    # # See `MEMORY.md` for GC, fiber-stack and buffer measurement notes.
    # # Fiber fan-out: `N.times { spawn }` × semaphore permits.
    ##
    # # A worker pool shaped as `FIBERS.times { spawn { ... } }` gated by a
    # # `Channel(Nil)` counting semaphore segfaulted in production
    # # (`Fiber::ExecutionContext::ThreadPool` starvation under hanging
    # # network I/O + subprocess load). This rule multiplies the two sides
    # # and flags products over the threshold.
    # #
    # # Three tiers (maximum statically resolvable precision):
    # # - both sides resolve to ints and the product exceeds the threshold
    # #   → `warning`/`medium` on the `spawn` line, showing F×P=N;
    # # - the `times → spawn` + `Channel(Nil)` semaphore shape matches but
    # #   some operand comes from config/CLI/args (unresolvable statically)
    # #   → single `info`/`low` per file: verify F×P ≤ threshold;
    # # - anything else (producers, collectors, prefills, `each` without
    # #   spawn, bare `spawn`, resolved products ≤ threshold) → silent.
    # #
    # # Semaphore recognition is structural, not nominal: `Channel(Nil)`
    # # type + nil-token prefill (`CAP.times { sem.send(nil) }`) + `receive`
    # # / `send(nil)` pairing. Task queues (`Channel(String).new(1024)`)
    # # and one-shot rendezvous never match.
    class SpawnFanOut < Rule
      # # Fibers × permits above this are a thread-pool starvation risk.
      FAN_OUT_THRESHOLD = 1000

      @fan_out_threshold = FAN_OUT_THRESHOLD

      def configure(params : Hash(String, YAML::Any)) : Nil
        @fan_out_threshold = int_param(params, "limit", FAN_OUT_THRESHOLD)
      end

      def id : String
        "CAT-051"
      end

      def severity : String
        "warning"
      end

      def description : String
        "Bound fiber fan-out (`N.times { spawn }` x semaphore permits) — flag products over 1000"
      end

      def initialize
        @ints = {} of String => Int32
        @sem_caps = {} of String => Int32?
        @sem_has_cap = Set(String).new
        @sem_prefilled = Set(String).new
        @times_stack = [] of {String, Int32?}
        @spawn_depth = 0
        @reported = false
      end

      def setup(file_path : String, source : String) : Nil
        @ints.clear
        @sem_caps.clear
        @sem_has_cap.clear
        @sem_prefilled.clear
        @times_stack.clear
        @spawn_depth = 0
        @reported = false
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        track_assign(node)
        track_semaphore_new(node)
        track_prefill(node)
        results = check_spawn(node, context)
        results.concat(check_receive(node, context))
        track_enter(node)
        results
      end

      def end_visit(node : Crystal::ASTNode) : Nil
        track_leave(node)
      end

      # # `X = <int>` constant folding (same-file only). Any non-literal
      # # reassignment invalidates — config/CLI values stay unknown, never 0.
      private def track_assign(node : Crystal::ASTNode) : Nil
        assignment = assignment_parts(node)
        return unless assignment

        target, value = assignment
        name = assign_name(target)
        return unless name

        if (lit = value).is_a?(Crystal::NumberLiteral) && (n = lit.value.to_i?)
          @ints[name] = n
        else
          @ints.delete(name)
        end
      end

      private def assignment_parts(node : Crystal::ASTNode) : {Crystal::ASTNode, Crystal::ASTNode}?
        case node
        when Crystal::Assign   then {node.target, node.value}
        when Crystal::OpAssign then {node.target, node.value}
        end
      end

      # # The name a constant-foldable assignment defines, if any.
      private def assign_name(target : Crystal::ASTNode) : String?
        case target
        when Crystal::Var, Crystal::InstanceVar, Crystal::ClassVar
          target.name
        when Crystal::Path
          target.names.size == 1 ? target.names.first : nil
        end
      end

      # # `sem = Channel(Nil).new(cap)` — record capacity (maybe unknown).
      private def track_semaphore_new(node : Crystal::ASTNode) : Nil
        return unless node.is_a?(Crystal::Assign)
        name = assign_name(node.target)
        return unless name
        call = node.value
        return unless call.is_a?(Crystal::Call) && call.name == "new"
        return unless nil_channel_call?(call)
        cap = call.args.first?
        @sem_caps[name] = cap ? fold_int(cap) : nil
        @sem_has_cap << name if cap
      end

      private def nil_channel_call?(call : Crystal::Call) : Bool
        generic = call.obj
        return false unless generic.is_a?(Crystal::Generic)
        gname = generic.name
        return false unless gname.is_a?(Crystal::Path) && gname.names == ["Channel"]
        return false unless generic.type_vars.size == 1
        tvar = generic.type_vars.first
        tvar.is_a?(Crystal::Path) && tvar.names == ["Nil"]
      end

      # # `CAP.times { sem.send(nil) }` — nil-token prefill proves the
      # # channel is a sized counting semaphore rather than a task queue or
      # # a completion channel (`done = Channel(Nil).new`).
      private def track_prefill(node : Crystal::ASTNode) : Nil
        return unless node.is_a?(Crystal::Call)
        if send_node = nil_token_send(node)
          if @sem_caps.has_key?(send_node) && @sem_has_cap.includes?(send_node)
            @sem_prefilled << send_node
          end
        end
      end

      # # `CAP.times { sem.send(nil) }` (bare or `V.sem.send(nil)`) →
      # # semaphore variable name, else nil.
      private def nil_token_send(times_call : Crystal::Call) : String?
        return nil unless times_call.name == "times"
        block = times_call.block
        return nil unless block
        body = block.body
        return nil unless body.is_a?(Crystal::Call)
        return nil unless body.name == "send" && body.args.size == 1 && body.block.nil?
        return nil unless body.args.first.is_a?(Crystal::NilLiteral)
        channel_name(body.obj)
      end

      # # Variable / ivar / simple call receiver name (e.g. `sem`, `@sem`, `V.sem`).
      private def channel_name(node : Crystal::ASTNode?) : String?
        case node
        when Crystal::Var, Crystal::InstanceVar, Crystal::ClassVar
          node.name
        when Crystal::Path
          node.names.size == 1 ? node.names.first : nil
        when Crystal::Call
          node.args.empty? && node.block.nil? ? node.name : nil
        end
      end

      # # `spawn` inside an `N.times` block: resolve both sides.
      private def check_spawn(node : Crystal::ASTNode, context : Context) : Array(Result)
        return [] of Result unless node.is_a?(Crystal::Block)
        call = node.call
        return [] of Result unless call.is_a?(Crystal::Call) && call.name == "spawn"
        return [] of Result if @times_stack.empty? || @reported
        bound_name, bound = @times_stack.last
        sem = best_semaphore
        return [] of Result unless sem
        @reported = true
        resolve_product(node, context, bound_name, sem, bound, @sem_caps[sem])
      end

      # # `sem.receive` inside the fan-out nest corroborates the link
      # # between this spawn loop and this semaphore. If the `spawn`-site
      # # emission already fired, stay silent (one finding per file).
      private def check_receive(node : Crystal::ASTNode, context : Context) : Array(Result)
        sem_name = receive_semaphore(node)
        return [] of Result unless sem_name
        return [] of Result unless fan_out_context?(sem_name)
        bound_name, bound = @times_stack.last
        @reported = true
        resolve_product(node, context, bound_name, sem_name, bound, @sem_caps[sem_name])
      end

      # # `sem.receive` inside a prefilled semaphore's fan-out nest →
      # # variable name, else nil.
      private def receive_semaphore(node : Crystal::ASTNode) : String?
        return nil unless node.is_a?(Crystal::Call)
        return nil unless node.name == "receive" && node.args.empty? && node.block.nil?
        channel_name(node.obj)
      end

      # # All corroborating conditions for a receive-site verdict.
      private def fan_out_context?(sem_name : String) : Bool
        return false unless @sem_caps.has_key?(sem_name)
        return false if @spawn_depth == 0 || @times_stack.empty? || @reported
        @sem_prefilled.includes?(sem_name)
      end

      # # Only a prefilled sized Channel(Nil) is a semaphore. A completion
      # # channel is also Channel(Nil), so a type match alone is not enough.
      private def best_semaphore : String?
        @sem_prefilled.first?
      end

      # # Shared verdict: known product over threshold → warning; known
      # # product at/below threshold → silent (un-report); anything with
      # # an unknown side → single info/low hint.
      private def resolve_product(node : Crystal::ASTNode, context : Context, bound_name : String, sem : String, bound : Int32?, cap : Int32?) : Array(Result)
        if b = bound
          if c = cap
            product = b * c
            return [] of Result if product <= @fan_out_threshold
            emit_known(node, context, bound_name, sem, b, c, product)
          else
            emit_unknown(node, context, bound_name, sem, "#{b} x ?")
          end
        else
          emit_unknown(node, context, bound_name, sem, "? x #{cap ? cap.to_s : "?"}")
        end
      end

      # # Resolve an int literal or a same-file constant/local.
      private def fold_int(node : Crystal::ASTNode) : Int32?
        case node
        when Crystal::NumberLiteral
          node.value.to_i?
        when Crystal::Var
          @ints[node.name]?
        when Crystal::Path
          node.names.size == 1 ? @ints[node.names.first]? : nil
        end
      end

      private def emit_known(node : Crystal::ASTNode, context : Context, bound_name : String, sem : String, fibers : Int32, permits : Int32, product : Int32) : Array(Result)
        line = node.location.try(&.line_number) || 0
        col = node.name_location.try(&.column_number) || 0
        [Result.new(
          rule_id: id,
          severity: severity,
          message: "Fiber fan-out #{fibers} (`#{bound_name}`) x #{permits} (`#{sem}`) = #{product} exceeds #{@fan_out_threshold} — thread-pool starvation risk",
          file: context.file,
          line: line,
          column: col,
          suggestion: "Lower the fiber count / semaphore permits so fibers x permits <= #{@fan_out_threshold}, or batch the queue in chunks with a pause",
          confidence: "medium",
        )]
      end

      private def emit_unknown(node : Crystal::ASTNode, context : Context, bound_name : String, sem : String, shape : String) : Array(Result)
        line = node.location.try(&.line_number) || 0
        col = node.name_location.try(&.column_number) || 0
        [Result.new(
          rule_id: id,
          severity: "info",
          message: "Unbounded fiber fan-out `#{bound_name}` x `#{sem}` (#{shape}; operands from config/CLI are invisible statically) — verify fibers x permits <= #{@fan_out_threshold}",
          file: context.file,
          line: line,
          column: col,
          suggestion: "Check the fiber count x semaphore permits in config/CLI; lower them or batch the queue",
          confidence: "low",
        )]
      end

      private def track_enter(node : Crystal::ASTNode) : Nil
        return unless node.is_a?(Crystal::Block)

        call = node.call
        return unless call.is_a?(Crystal::Call)

        case call.name
        when "times"
          @times_stack << times_bound(call)
        when "spawn"
          @spawn_depth += 1
        end
      end

      # # `<n>.times` bound as {label, amount}; the amount is nil when unknown.
      private def times_bound(call : Crystal::Call) : {String, Int32?}
        recv = call.obj
        case recv
        when Crystal::NumberLiteral
          {recv.value, recv.value.to_i?}
        when Crystal::Var
          {recv.name, fold_int(recv)}
        when Crystal::Path
          recv.names.size == 1 ? {recv.names.first, fold_int(recv)} : {"?", nil}
        else
          {"?", nil}
        end
      end

      private def track_leave(node : Crystal::ASTNode) : Nil
        if node.is_a?(Crystal::Block) && (call = node.call).is_a?(Crystal::Call)
          if call.name == "times"
            @times_stack.pop unless @times_stack.empty?
          elsif call.name == "spawn"
            @spawn_depth -= 1
          end
        end
      end

      Rule.all << self.new
    end
  end
end
