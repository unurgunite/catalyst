require "../../spec_helper"

private def lsp_frame(payload : String) : String
  "Content-Length: #{payload.bytesize}\r\n\r\n#{payload}"
end

private def lsp_request(id : Int32, method : String, params : String = "{}") : String
  lsp_frame(%({"jsonrpc":"2.0","id":#{id},"method":#{method.to_json},"params":#{params}}))
end

private def lsp_notification(method : String, params : String = "{}") : String
  lsp_frame(%({"jsonrpc":"2.0","method":#{method.to_json},"params":#{params}}))
end

private def read_lsp_length(io : IO) : Int32?
  length = nil
  while line = io.gets('\n')
    stripped = line.strip
    break if stripped.empty?
    if match = /\AContent-Length:\s*(\d+)\z/i.match(stripped)
      length = match[1].to_i
    end
  end
  length
end

private def read_lsp_messages(io : IO) : Array(JSON::Any)
  messages = [] of JSON::Any
  while length = read_lsp_length(io)
    bytes = Bytes.new(length)
    io.read_fully(bytes)
    messages << JSON.parse(String.new(bytes))
  end
  messages
end

private def run_lsp(input : String) : Array(JSON::Any)
  output = IO::Memory.new
  server = Catalyst::LSP::Server.new(IO::Memory.new(input), output, Catalyst::Config.default, IO::Memory.new)
  server.run.should eq(0)
  output.pos = 0
  read_lsp_messages(output)
end

private def utf16_size(text : String) : Int32
  text.each_char.sum { |char| char.ord > 0xFFFF ? 2 : 1 }
end

describe Catalyst::LSP::Server do
  it "answers initialize and shutdown/exit" do
    input = lsp_request(1, "initialize") +
            lsp_notification("initialized") +
            lsp_request(2, "shutdown") +
            lsp_notification("exit")
    messages = run_lsp(input)
    init = messages.find! { |message| message["id"]?.try(&.as_i?) == 1 }
    capabilities = init["result"]["capabilities"]
    capabilities["hoverProvider"].as_bool.should be_true
    capabilities["codeActionProvider"].as_bool.should be_true
    capabilities["textDocumentSync"]["openClose"].as_bool.should be_true
    messages.any? { |message| message["id"]?.try(&.as_i?) == 2 && message["result"].to_json == "null" }.should be_true
  end

  it "publishes diagnostics, hover and a safe code action" do
    uri = "file:///tmp/lsp_example.cr"
    text = "x = [3, 1].sort.first\n"
    did_open = %({"textDocument":{"uri":#{uri.to_json},"languageId":"crystal","version":1,"text":#{text.to_json}}})
    hover = %({"textDocument":{"uri":#{uri.to_json}},"position":{"line":0,"character":0}})
    action = %({"textDocument":{"uri":#{uri.to_json}},"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":23}},"context":{"diagnostics":[]}})
    input = lsp_request(1, "initialize") +
            lsp_notification("initialized") +
            lsp_notification("textDocument/didOpen", did_open) +
            lsp_request(2, "textDocument/hover", hover) +
            lsp_request(3, "textDocument/codeAction", action) +
            lsp_request(4, "shutdown") +
            lsp_notification("exit")

    messages = run_lsp(input)
    publish = messages.find! { |message| message["method"]?.try(&.as_s?) == "textDocument/publishDiagnostics" }
    diagnostics = publish["params"]["diagnostics"].as_a
    diagnostics.size.should eq(1)
    diagnostics.first["code"].as_s.should eq("CAT-001")
    diagnostics.first["severity"].as_i.should eq(2)

    hover_response = messages.find! { |message| message["id"]?.try(&.as_i?) == 2 }
    contents = hover_response["result"]["contents"]["value"].as_s
    contents.should contain("CAT-001")
    contents.should contain("warning")
    contents.should contain("min")

    action_response = messages.find! { |message| message["id"]?.try(&.as_i?) == 3 }
    actions = action_response["result"].as_a
    actions.size.should eq(1)
    actions.first["kind"].as_s.should eq("quickfix")
    edit = actions.first["edit"]["changes"][uri].as_a.first
    edit["newText"].as_s.should eq("x = [3, 1].min\n")
  end

  it "offers no code action for a finding without a safe fix" do
    uri = "file:///tmp/lsp_unfixable.cr"
    text = "list = [1, 2, 3]\nitems.each do |i|\n  list.includes?(i)\nend\n"
    did_open = %({"textDocument":{"uri":#{uri.to_json},"languageId":"crystal","version":1,"text":#{text.to_json}}})
    action = %({"textDocument":{"uri":#{uri.to_json}},"range":{"start":{"line":0,"character":0},"end":{"line":3,"character":0}},"context":{"diagnostics":[]}})
    input = lsp_notification("textDocument/didOpen", did_open) +
            lsp_request(2, "textDocument/codeAction", action) +
            lsp_request(3, "shutdown") +
            lsp_notification("exit")
    messages = run_lsp(input)
    response = messages.find! { |message| message["id"]?.try(&.as_i?) == 2 }
    response["result"].as_a.should be_empty
  end

  it "clears diagnostics on didChange and didClose" do
    uri = "file:///tmp/lsp_change.cr"
    open_params = %({"textDocument":{"uri":#{uri.to_json},"languageId":"crystal","version":1,"text":"x = [3, 1].sort.first\\n"}})
    change_params = %({"textDocument":{"uri":#{uri.to_json},"version":2},"contentChanges":[{"text":"x = 1\\n"}]})
    close_params = %({"textDocument":{"uri":#{uri.to_json}}})
    input = lsp_notification("textDocument/didOpen", open_params) +
            lsp_notification("textDocument/didChange", change_params) +
            lsp_notification("textDocument/didClose", close_params) +
            lsp_request(1, "shutdown") +
            lsp_notification("exit")
    messages = run_lsp(input)
    publishes = messages.select { |message| message["method"]?.try(&.as_s?) == "textDocument/publishDiagnostics" }
    publishes.size.should eq(3)
    publishes[0]["params"]["diagnostics"].as_a.size.should eq(1)
    publishes[1]["params"]["diagnostics"].as_a.should be_empty
    publishes[2]["params"]["diagnostics"].as_a.should be_empty
  end

  it "uses UTF-16 code units for diagnostic and edit positions" do
    uri = "file:///tmp/lsp_utf16.cr"
    text = "note = \"😀\"; x = [3, 1].sort.first"
    did_open = %({"textDocument":{"uri":#{uri.to_json},"languageId":"crystal","version":1,"text":#{text.to_json}}})
    action = %({"textDocument":{"uri":#{uri.to_json}},"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":60}},"context":{"diagnostics":[]}})
    input = lsp_notification("textDocument/didOpen", did_open) +
            lsp_request(2, "textDocument/codeAction", action) +
            lsp_request(3, "shutdown") +
            lsp_notification("exit")
    messages = run_lsp(input)
    diagnostic = messages.find! { |message| message["method"]?.try(&.as_s?) == "textDocument/publishDiagnostics" }["params"]["diagnostics"].as_a.first
    first_index = text.index("first") || 0
    diagnostic["range"]["start"]["character"].as_i.should eq(utf16_size(text[0, first_index]))
    edit = messages.find! { |message| message["id"]?.try(&.as_i?) == 2 }["result"].as_a.first["edit"]["changes"][uri].as_a.first
    edit["range"]["end"]["character"].as_i.should eq(utf16_size(text))
  end

  it "offers a combined quickfix for multiple findings" do
    uri = "file:///tmp/lsp_multi.cr"
    text = "x = [3, 1].sort.first\ny = [4, 2].sort.first\n"
    did_open = %({"textDocument":{"uri":#{uri.to_json},"languageId":"crystal","version":1,"text":#{text.to_json}}})
    action = %({"textDocument":{"uri":#{uri.to_json}},"range":{"start":{"line":0,"character":0},"end":{"line":1,"character":23}},"context":{"diagnostics":[]}})
    input = lsp_notification("textDocument/didOpen", did_open) +
            lsp_request(2, "textDocument/codeAction", action) +
            lsp_request(3, "shutdown") +
            lsp_notification("exit")
    messages = run_lsp(input)
    actions = messages.find! { |message| message["id"]?.try(&.as_i?) == 2 }["result"].as_a
    actions.size.should eq(3)
    combined = actions.find! { |item| item["title"].as_s == "Fix all 2 findings" }
    new_text = combined["edit"]["changes"][uri].as_a.first["newText"].as_s
    new_text.should eq("x = [3, 1].min\ny = [4, 2].min\n")
  end
end
