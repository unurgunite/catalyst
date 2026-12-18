require "json"

module Catalyst
  module LSP
    # # Minimal Language Server Protocol server over stdio.
    ##
    # # Supports `initialize`, full-sync document open/change/close,
    # # `publishDiagnostics`, `hover`, `codeAction` (safe fixes only),
    # # `shutdown` and `exit`. Transport is JSON-RPC 2.0 with
    # # `Content-Length` framing; all protocol output goes to `output`,
    # # diagnostics from the runner go to `io` (STDERR by default).
    class Server
      SEVERITY_NUMBERS = {"error" => 1, "warning" => 2, "info" => 3, "hint" => 4}

      def initialize(@input : IO = STDIN, @output : IO = STDOUT,
                     @config : Config = Config.default, @io : IO = STDERR)
        @documents = {} of String => String
        @results = {} of String => Array(Result)
        @runner = Runner.new(@config, Options.new, @io)
        @exit_requested = false
      end

      # # Read framed JSON-RPC messages until EOF or `exit`.
      def run : Int32
        loop do
          message = read_message
          break unless message
          handle(message)
          break if @exit_requested
        end
        0
      end

      # # Read one `Content-Length`-framed JSON message, or nil on EOF.
      private def read_message : JSON::Any?
        length = nil
        while line = @input.gets('\n')
          stripped = line.strip
          break if stripped.empty?
          if match = /\AContent-Length:\s*(\d+)\z/i.match(stripped)
            length = match[1].to_i?
          end
        end
        return nil unless length

        bytes = Bytes.new(length)
        @input.read_fully(bytes)
        JSON.parse(String.new(bytes))
      rescue IO::EOFError | JSON::ParseException
        nil
      end

      private def write_json(message : String) : Nil
        @output.print "Content-Length: #{message.bytesize}\r\n\r\n"
        @output.print message
        @output.flush
      end

      private def respond_raw(id : JSON::Any?, result_json : String) : Nil
        id_json = id ? id.to_json : "null"
        write_json(%({"jsonrpc":"2.0","id":#{id_json},"result":#{result_json}}))
      end

      private def notify(method : String, params_json : String) : Nil
        write_json(%({"jsonrpc":"2.0","method":#{method.to_json},"params":#{params_json}}))
      end

      private def handle(message : JSON::Any) : Nil
        method = message["method"]?.try(&.as_s?)
        return unless method
        id = message["id"]?
        params = message["params"]?
        return if handle_lifecycle(method, id)

        handle_document(method, id, params)
      end

      private def handle_lifecycle(method : String, id : JSON::Any?) : Bool
        case method
        when "initialize"
          respond_raw(id, initialize_result)
          true
        when "initialized", "$/setTrace"
          true
        when "shutdown"
          respond_raw(id, "null")
          true
        when "exit"
          @exit_requested = true
          true
        else
          false
        end
      end

      private def handle_document(method : String, id : JSON::Any?, params : JSON::Any?) : Nil
        case method
        when "textDocument/didOpen"    then did_open(params)
        when "textDocument/didChange"  then did_change(params)
        when "textDocument/didClose"   then did_close(params)
        when "textDocument/hover"      then respond_raw(id, hover_result(params))
        when "textDocument/codeAction" then respond_raw(id, code_actions(params))
        else
          method_not_found(id, method) if id
        end
      end

      private def initialize_result : String
        {
          "capabilities" => {
            "textDocumentSync"   => {"openClose" => true, "change" => 1},
            "hoverProvider"      => true,
            "codeActionProvider" => true,
          },
          "serverInfo" => {"name" => "catalyst", "version" => Catalyst::VERSION},
        }.to_json
      end

      private def method_not_found(id : JSON::Any, method : String) : Nil
        error = {"code" => -32601, "message" => "Method not found: #{method}"}
        write_json(%({"jsonrpc":"2.0","id":#{id.to_json},"error":#{error.to_json}}))
      end

      private def did_open(params : JSON::Any?) : Nil
        return unless params
        document = params["textDocument"]?
        return unless document
        uri = document["uri"]?.try(&.as_s?)
        text = document["text"]?.try(&.as_s?)
        return unless uri && text
        @documents[uri] = text
        analyze_and_publish(uri)
      end

      private def did_change(params : JSON::Any?) : Nil
        return unless params
        document = params["textDocument"]?
        changes = params["contentChanges"]?
        return unless document && changes
        uri = document["uri"]?.try(&.as_s?)
        return unless uri
        # Full sync: the last change carries the full document text.
        last = changes.as_a?.try(&.last?)
        text = last.try(&.["text"]?).try(&.as_s?)
        return unless text
        @documents[uri] = text
        analyze_and_publish(uri)
      end

      private def did_close(params : JSON::Any?) : Nil
        return unless params
        document = params["textDocument"]?
        return unless document
        uri = document["uri"]?.try(&.as_s?)
        return unless uri
        @documents.delete(uri)
        @results.delete(uri)
        publish_diagnostics(uri, [] of Result)
      end

      private def analyze_and_publish(uri : String) : Nil
        text = @documents[uri]? || ""
        results = Formatter.filter_by_severity(@runner.analyze_source(uri, text), @config.severity)
        @results[uri] = results
        publish_diagnostics(uri, results)
      end

      private def publish_diagnostics(uri : String, results : Array(Result)) : Nil
        text = @documents[uri]? || ""
        items = String.build do |io|
          io << '['
          results.each_with_index do |result, index|
            io << ',' if index > 0
            io << diagnostic_json(text, result)
          end
          io << ']'
        end
        notify("textDocument/publishDiagnostics", %({"uri":#{uri.to_json},"diagnostics":#{items}}))
      end

      private def diagnostic_json(text : String, result : Result) : String
        start_line = result.line > 0 ? result.line - 1 : 0
        line_text = text.lines[start_line]? || ""
        start_char = utf16_column(line_text, result.column - 1)
        end_char = utf16_units(line_text)
        {
          "range" => {
            "start" => {"line" => start_line, "character" => start_char},
            "end"   => {"line" => start_line, "character" => end_char},
          },
          "severity" => SEVERITY_NUMBERS[result.severity]? || 3,
          "code"     => result.rule_id,
          "source"   => "catalyst",
          "message"  => result.message,
        }.to_json
      end

      private def clamp_column(column : Int32, line_size : Int32) : Int32
        return 0 if column < 0
        column > line_size ? line_size : column
      end

      private def utf16_units(text : String) : Int32
        text.each_char.sum { |char| char.ord > 0xFFFF ? 2 : 1 }
      end

      private def utf16_column(line_text : String, char_column : Int32) : Int32
        clamped = clamp_column(char_column, line_text.size)
        utf16_units(line_text[0, clamped])
      end

      private def char_index_at(line_text : String, units : Int32) : Int32
        return 0 if units <= 0
        consumed = 0
        index = 0
        line_text.each_char do |char|
          width = char.ord > 0xFFFF ? 2 : 1
          return index if consumed + width > units
          consumed += width
          index += 1
        end
        line_text.size
      end

      private def hover_result(params : JSON::Any?) : String
        return "null" unless params
        uri = params["textDocument"]?.try(&.["uri"]?).try(&.as_s?)
        position = params["position"]?
        return "null" unless uri && position
        line = position["line"]?.try(&.as_i?).try(&.to_i32) || 0
        character = position["character"]?.try(&.as_i?).try(&.to_i32) || 0
        line_text = (@documents[uri]? || "").lines[line]? || ""
        result = result_at(uri, line, char_index_at(line_text, character))
        return "null" unless result

        contents = hover_text(result)
        {
          "contents" => {"kind" => "markdown", "value" => contents},
        }.to_json
      end

      private def result_at(uri : String, line : Int32, character : Int32) : Result?
        candidates = (@results[uri]? || [] of Result).select { |result| result.line == line + 1 }
        return nil if candidates.empty?
        before = candidates.select { |result| result.column <= character + 1 }
        before.empty? ? candidates.first? : before.max_by(&.column)
      end

      private def hover_text(result : Result) : String
        text = String.build do |io|
          io << "**" << result.rule_id << "** (" << result.severity
          io << ", confidence: " << result.confidence << ")\n\n" << result.message
          if suggestion = result.suggestion
            io << "\n\n**Suggestion:** " << suggestion
          end
        end
        text
      end

      private def code_actions(params : JSON::Any?) : String
        return "[]" unless params
        uri = params["textDocument"]?.try(&.["uri"]?).try(&.as_s?)
        return "[]" unless uri
        text = @documents[uri]? || ""
        actions = [] of String
        fixable = [] of Result
        results_in_range(uri, params).each do |result|
          updated = safe_fix(text, result)
          next unless updated
          fixable << result
          actions << action_json(uri, text, "Fix #{result.rule_id}: #{result.message}", updated)
        end
        add_fix_all_action(actions, uri, text, fixable)
        "[#{actions.join(",")}]"
      end

      private def add_fix_all_action(actions : Array(String), uri : String, text : String, fixable : Array(Result)) : Nil
        return if fixable.size < 2
        updated = safe_fix(text, fixable)
        return unless updated
        actions << action_json(uri, text, "Fix all #{fixable.size} findings", updated)
      end

      private def results_in_range(uri : String, params : JSON::Any) : Array(Result)
        results = @results[uri]? || [] of Result
        range = params["range"]?
        return results unless range
        start_line = range["start"]?.try(&.["line"]?).try(&.as_i?) || 0
        end_line = range["end"]?.try(&.["line"]?).try(&.as_i?) || start_line
        results.select do |result|
          line = result.line > 0 ? result.line - 1 : 0
          line >= start_line && line <= end_line
        end
      end

      # # Apply findings' fixes to the in-memory text and verify the result
      # # still parses before offering it as a code action.
      private def safe_fix(text : String, result : Result) : String?
        safe_fix(text, [result])
      end

      private def safe_fix(text : String, results : Array(Result)) : String?
        return nil if results.empty? || !results.all?(&.fixable?)
        updated = @runner.rewrite_for_test(text, results)
        return nil if updated == text
        return nil unless parses?(updated)

        updated
      end

      private def parses?(source : String) : Bool
        Crystal::Parser.new(source).parse
        true
      rescue Crystal::SyntaxException
        false
      end

      private def action_json(uri : String, text : String, title : String, updated : String) : String
        end_line, end_char = end_position(text)
        edit_range = {
          "start" => {"line" => 0, "character" => 0},
          "end"   => {"line" => end_line, "character" => end_char},
        }
        {
          "title" => title,
          "kind"  => "quickfix",
          "edit"  => {
            "changes" => {
              uri => [{"range" => edit_range, "newText" => updated}],
            },
          },
        }.to_json
      end

      private def end_position(text : String) : {Int32, Int32}
        line = 0
        character = 0
        text.each_char do |char|
          if char == '\n'
            line += 1
            character = 0
          else
            character += char.ord > 0xFFFF ? 2 : 1
          end
        end
        {line, character}
      end
    end
  end
end
