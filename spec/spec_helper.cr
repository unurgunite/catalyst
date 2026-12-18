require "spec"
require "../src/catalyst"
require "file_utils"

# # Parse Crystal source code into an AST node.
def parse_code(code : String) : Crystal::ASTNode
  Crystal::Parser.new(code).parse
end

# # Run a single rule against Crystal source code.
# # Returns all findings produced by the rule.
def run_rule(rule : Catalyst::Rule, code : String) : Array(Catalyst::Result)
  ast = parse_code(code)
  context = Catalyst::Context.new("test.cr", code)
  rule.setup("test.cr", code)
  visitor = Catalyst::Visitors::FileVisitor.new([rule] of Catalyst::Rule, context)
  ast.accept(visitor)
  visitor.results
end

# # Assert a rule produces exactly `expected_count` findings for given code.
def assert_finding(rule : Catalyst::Rule, code : String, expected_count : Int32 = 1)
  results = run_rule(rule, code)
  results.size.should eq(expected_count)
end

# # Assert a rule produces no findings for given code.
def assert_no_finding(rule : Catalyst::Rule, code : String)
  assert_finding(rule, code, 0)
end

# --- Filesystem and config helpers for the CLI and runner specs ---
def temp_dir(&)
  dir = File.join(Dir.tempdir, "catalyst_spec_#{Random.rand(1_000_000_000)}")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

def write(dir : String, name : String, content : String) : String
  path = File.join(dir, name)
  File.write(path, content)
  path
end

# Exercise a rule's public fix output. Span edits are applied to the
# reported line so existing single-line expectations stay readable; a
# multi-line edit is covered by Runner specs instead.
def fix_for(rule : Catalyst::Rule, code : String) : String?
  result = run_rule(rule, code).first?
  return nil unless result
  if edit = result.fix_edit
    return nil unless edit.start_line == edit.end_line
    lines = code.lines
    line = lines[edit.start_line - 1]?
    return nil unless line
    start_index = edit.start_column - 1
    end_index = edit.end_column
    return line[0...start_index] + edit.replacement + line[end_index..]
  end
  result.fix_replacement
end

# Apply every fix emitted by a rule to the source. Used for a line that has
# two independent AST spans; a legacy whole-line replacement still stops at
# one edit because the ranges overlap.
def fix_all_for(rule : Catalyst::Rule, code : String) : String?
  results = run_rule(rule, code)
  return nil if results.empty?
  runner = Catalyst::Runner.new(Catalyst::Config.default, Catalyst::Options.new, IO::Memory.new)
  updated = runner.rewrite_for_test(code, results)
  updated == code ? nil : updated
end

def full_config(rules_yaml : String = "") : Catalyst::Config
  Catalyst::Config.from_yaml("severity: warning\nformat: terminal\nrules:\n#{rules_yaml}ignore: []\npaths: []\n")
end
