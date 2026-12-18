require "./spec_helper"

private def run_on_fixture(code : String, config : Catalyst::Config = Catalyst::Config.default, options : Catalyst::Options = Catalyst::Options.new) : Array(Catalyst::Result)
  dir = File.join(Dir.tempdir, "catalyst_spec_#{Random.rand(1_000_000_000)}")
  Dir.mkdir_p(dir)
  path = File.join(dir, "sample.cr")
  begin
    File.write(path, code)
    Catalyst::Runner.new(config, options).run([path])
  ensure
    File.delete(path) if File.exists?(path)
    Dir.delete(dir) if Dir.exists?(dir)
  end
end

private def config_with_rules(rules_yaml : String) : Catalyst::Config
  Catalyst::Config.from_yaml("severity: warning\nformat: terminal\nrules:\n#{rules_yaml}ignore: []\npaths: []\n")
end

FIXTURE_CODE = "list = [9, 8, 7, 6, 5, 4, 3, 2, 1]\n[3, 1, 2].sort.first\nitems.each { |i| list.includes?(i) }\n"

describe Catalyst::Runner do
  it "runs all rules by default" do
    ids = run_on_fixture(FIXTURE_CODE).map(&.rule_id).to_set
    ids.should contain("CAT-001")
    ids.should contain("CAT-004")
  end

  it "honors --rules allowlist" do
    options = Catalyst::Options.new
    options.rules = ["CAT-001"]
    ids = run_on_fixture(FIXTURE_CODE, options: options).map(&.rule_id).to_set
    ids.should contain("CAT-001")
    ids.should_not contain("CAT-004")
  end

  it "honors --ignore denylist" do
    options = Catalyst::Options.new
    options.ignore = ["CAT-004"]
    ids = run_on_fixture(FIXTURE_CODE, options: options).map(&.rule_id).to_set
    ids.should contain("CAT-001")
    ids.should_not contain("CAT-004")
  end

  it "honors config.rules enabled flag" do
    config = config_with_rules("  CAT-004:\n    enabled: false\n")
    ids = run_on_fixture(FIXTURE_CODE, config).map(&.rule_id).to_set
    ids.should contain("CAT-001")
    ids.should_not contain("CAT-004")
  end

  it "honors config.rules severity override" do
    config = config_with_rules("  CAT-001:\n    severity: error\n")
    results = run_on_fixture(FIXTURE_CODE, config)
    cat001 = results.select { |result| result.rule_id == "CAT-001" }
    cat001.should_not be_empty
    cat001.each(&.severity.should(eq("error")))
  end

  it "falls back to config.paths when no CLI paths given" do
    dir = File.join(Dir.tempdir, "catalyst_spec_#{Random.rand(1_000_000_000)}")
    Dir.mkdir_p(dir)
    begin
      File.write(File.join(dir, "sample.cr"), FIXTURE_CODE)
      # Escape backslashes: raw Windows temp paths break YAML double quotes.
      yaml_dir = dir.gsub("\\", "\\\\")
      config = Catalyst::Config.from_yaml(<<-YAML)
        severity: warning
        format: terminal
        rules: {}
        ignore: []
        paths: ["#{yaml_dir}"]
        YAML
      ids = Catalyst::Runner.new(config, Catalyst::Options.new).run([] of String).map(&.rule_id).to_set
      ids.should contain("CAT-001")
    ensure
      File.delete(File.join(dir, "sample.cr")) if File.exists?(File.join(dir, "sample.cr"))
      Dir.delete(dir) if Dir.exists?(dir)
    end
  end
  describe "rule params" do
    it "lets config override a rule threshold" do
      temp_dir do |dir|
        code = "def f : String | Int32 | Bool | Nil\n  nil\nend\n"
        path = write(dir, "u.cr", code)
        options = Catalyst::Options.new
        options.rules = ["CAT-016"]

        low = full_config("  CAT-016:\n    params:\n      threshold: 3\n")
        Catalyst::Runner.new(low, options).run([path]).size.should eq(1)

        high = full_config("  CAT-016:\n    params:\n      threshold: 9\n")
        Catalyst::Runner.new(high, options).run([path]).size.should eq(0)
      end
    end
  end

  describe "opt-in rules" do
    it "excludes them by default" do
      temp_dir do |dir|
        path = write(dir, "t.cr", "Thread.new { work }\n")
        Catalyst::Runner.new(full_config, Catalyst::Options.new).run([path]).size.should eq(0)
      end
    end

    it "reaches them through --rules" do
      temp_dir do |dir|
        path = write(dir, "t.cr", "Thread.new { work }\n")
        options = Catalyst::Options.new
        options.rules = ["CAT-049"]
        ids = Catalyst::Runner.new(full_config, options).run([path]).map(&.rule_id)
        ids.should contain("CAT-049")
      end
    end

    it "re-reaches them through config enabled: true" do
      temp_dir do |dir|
        path = write(dir, "t.cr", "Thread.new { work }\n")
        config = full_config("  CAT-049:\n    enabled: true\n")
        ids = Catalyst::Runner.new(config, Catalyst::Options.new).run([path]).map(&.rule_id)
        ids.should contain("CAT-049")
      end
    end
  end

  describe "file collection" do
    # Windows used to analyze the same file twice when a directory and a file
    # inside it were both passed: File.join produced `C:\dir\a.cr`, the glob
    # result came back as `C:/dir/a.cr`, and `uniq!` compared raw strings.
    # `./` segments give the same mismatch on any platform.
    it "recognizes a different spelling of the same file" do
      temp_dir do |dir|
        path = write(dir, "a.cr", "[3, 1].sort.first\n")
        alternate = path.sub("/a.cr", "/./a.cr")
        runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
        runner.collect_files_for_test([path, alternate]).size.should eq(1)
      end
    end

    it "analyzes an overlapping directory and file only once" do
      temp_dir do |dir|
        path = write(dir, "a.cr", "[3, 1].sort.first\n")
        runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
        runner.collect_files_for_test([dir, path]).size.should eq(1)
      end
    end

    it "counts a missing path as an error" do
      runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
      runner.run(["/nonexistent/definitely-missing.cr"])
      runner.errors.should eq(1)
    end

    it "counts a parse error as an error" do
      temp_dir do |dir|
        path = write(dir, "bad.cr", "def (\n")
        runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
        runner.run([path])
        runner.errors.should eq(1)
      end
    end
  end

  describe "--fix safety" do
    it "never writes a rewrite that does not parse" do
      temp_dir do |dir|
        path = write(dir, "a.cr", "class Foo\n  Regex.new(\"user-id\")\nend\n")
        options = Catalyst::Options.new
        options.fix = true
        Catalyst::Runner.new(full_config, options).run([path])

        fixed = File.read(path)
        fixed.should contain("USER_ID = Regex.new(\"user-id\")")
        # The rewritten file must still compile.
        Crystal::Parser.new(fixed).parse
      end
    end

    it "does not define an undefined bare constant" do
      temp_dir do |dir|
        path = write(dir, "b.cr", "class Foo\n  Regex.new(\"user-id\")\nend\n")
        options = Catalyst::Options.new
        options.fix = true
        Catalyst::Runner.new(full_config, options).run([path])
        File.read(path).each_line do |line|
          stripped = line.strip
          next if stripped.includes?("class") || stripped == "end"
          # Any emitted fix must keep the constructor visible on the line.
          stripped.should contain("Regex.new")
        end
      end
    end

    it "writes nothing in --dry-run mode" do
      temp_dir do |dir|
        original = "class Foo\n  Regex.new(\"user-id\")\nend\n"
        path = write(dir, "c.cr", original)
        options = Catalyst::Options.new
        options.fix = true
        options.dry_run = true
        Catalyst::Runner.new(full_config, options).run([path])

        File.read(path).should eq(original)
        File.exists?("#{path}.bak").should be_false
      end
    end

    # --dry-run on its own used to do nothing at all: the fix pass was only
    # reached when --fix was also passed, so "show me what you would change"
    # printed the findings and said nothing about fixes.
    it "reports what it would change when --dry-run is used without --fix" do
      temp_dir do |dir|
        original = "arr = [3, 1, 2]\nputs arr.sort.first\n"
        path = write(dir, "e.cr", original)
        options = Catalyst::Options.new
        options.dry_run = true
        io = IO::Memory.new
        Catalyst::Runner.new(full_config, options, io).run([path])

        io.to_s.should contain("would fix")
        File.read(path).should eq(original)
        File.exists?("#{path}.bak").should be_false
      end
    end

    it "never overwrites an existing backup" do
      temp_dir do |dir|
        path = write(dir, "d.cr", "class Foo\n  Regex.new(\"user-id\")\nend\n")
        File.write("#{path}.bak", "ORIGINAL BACKUP")
        options = Catalyst::Options.new
        options.fix = true
        Catalyst::Runner.new(full_config, options).run([path])

        File.read("#{path}.bak").should eq("ORIGINAL BACKUP")
      end
    end

    it "preserves the trailing newline" do
      temp_dir do |dir|
        path = write(dir, "e.cr", "class Foo\n  Regex.new(\"user-id\")\nend\n")
        options = Catalyst::Options.new
        options.fix = true
        Catalyst::Runner.new(full_config, options).run([path])
        File.read(path).should end_with("\n")
      end
    end
  end
end

private def span_result(rule_id : String, edit : Catalyst::FixEdit, line : Int32 = edit.start_line) : Catalyst::Result
  Catalyst::Result.new(
    rule_id: rule_id,
    severity: "warning",
    message: "test finding",
    file: "test.cr",
    line: line,
    column: edit.start_column,
    fix_edit: edit,
  )
end

private def edit(start_line : Int32, start_column : Int32, end_line : Int32, end_column : Int32, replacement : String) : Catalyst::FixEdit
  Catalyst::FixEdit.new(start_line, start_column, end_line, end_column, replacement)
end

class BadFixRule < Catalyst::Rule
  def id : String
    "TEST-BAD-FIX"
  end

  def severity : String
    "warning"
  end

  def description : String
    "Test rule that emits a rewrite which cannot parse"
  end

  def enabled_by_default? : Bool
    false
  end

  def check(node : Crystal::ASTNode, context : Catalyst::Context) : Array(Catalyst::Result)
    return [] of Catalyst::Result unless node.is_a?(Crystal::Call)
    return [] of Catalyst::Result unless node.name == "sort"
    line = node.location.try(&.line_number) || 0
    text = context.line_text(line)
    [Catalyst::Result.new(
      rule_id: id,
      severity: severity,
      message: "bad fix",
      file: context.file,
      line: line,
      column: 1,
      fix_edit: Catalyst::FixEdit.new(line, 1, line, text.size, "("),
    )]
  end
end

describe "span edits" do
  it "applies two independent edits on one line" do
    source = "abcdef\n"
    results = [
      span_result("TEST-1", edit(1, 2, 1, 2, "B")),
      span_result("TEST-2", edit(1, 5, 1, 5, "E")),
    ]
    runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
    runner.rewrite_for_test(source, results).should eq("aBcdEf\n")
  end

  it "rejects an overlapping edit and reports it" do
    io = IO::Memory.new
    runner = Catalyst::Runner.new(full_config, Catalyst::Options.new, io)
    results = [
      span_result("TEST-1", edit(1, 2, 1, 4, "X")),
      span_result("TEST-2", edit(1, 3, 1, 5, "Y")),
    ]

    runner.rewrite_for_test("abcdef\n", results).should eq("aXef\n")
    io.to_s.should contain("overlapping fix")
  end

  it "applies a multi-line edit" do
    source = "foo\nbar\n"
    runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
    runner.rewrite_for_test(source, [span_result("TEST-1", edit(1, 2, 2, 1, "X"))])
      .should eq("fXar\n")
  end

  it "ignores a no-op edit" do
    source = "abc\n"
    runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
    runner.rewrite_for_test(source, [span_result("TEST-1", edit(1, 1, 1, 3, "abc"))])
      .should eq(source)
  end

  it "preserves CRLF line endings" do
    source = "a\r\nb\r\n"
    runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
    runner.rewrite_for_test(source, [span_result("TEST-1", edit(1, 1, 1, 1, "A"))])
      .should eq("A\r\nb\r\n")
  end

  it "rejects an out-of-range span" do
    io = IO::Memory.new
    runner = Catalyst::Runner.new(full_config, Catalyst::Options.new, io)
    runner.rewrite_for_test("abc\n", [span_result("TEST-1", edit(1, 9, 1, 9, "X"))])
      .should eq("abc\n")
    io.to_s.should contain("fix span")
  end

  it "does not write a rewrite that fails to parse" do
    saved = Catalyst::Rule.all.dup
    bad = BadFixRule.new
    Catalyst::Rule.all << bad
    begin
      temp_dir do |dir|
        path = write(dir, "bad_fix.cr", "x = [3, 1].sort.first\n")
        options = Catalyst::Options.new
        options.fix = true
        options.rules = ["TEST-BAD-FIX"]
        io = IO::Memory.new
        Catalyst::Runner.new(full_config, options, io).run([path])

        File.read(path).should eq("x = [3, 1].sort.first\n")
        File.exists?("#{path}.bak").should be_false
        io.to_s.should contain("result would not parse")
      end
    ensure
      Catalyst::Rule.all.clear
      Catalyst::Rule.all.concat(saved)
    end
  end
end

describe "scan roots" do
  it "skips vendored directories by default" do
    temp_dir do |dir|
      ["src/a.cr", "lib/dep/b.cr", "vendor/c.cr", "build/d.cr"].each do |name|
        path = File.join(dir, name)
        Dir.mkdir_p(File.dirname(path))
        File.write(path, "x = [3, 1].sort.first\n")
      end
      runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
      files = runner.collect_files_for_test([dir])
      files.size.should eq(1)
      files.first.gsub("\\", "/").ends_with?("src/a.cr").should be_true
    end
  end

  it "includes vendored directories with --include-deps" do
    temp_dir do |dir|
      ["src/a.cr", "lib/dep/b.cr", "vendor/c.cr", "build/d.cr"].each do |name|
        path = File.join(dir, name)
        Dir.mkdir_p(File.dirname(path))
        File.write(path, "x = [3, 1].sort.first\n")
      end
      options = Catalyst::Options.new
      options.include_deps = true
      runner = Catalyst::Runner.new(full_config, options)
      runner.collect_files_for_test([dir]).size.should eq(4)
    end
  end

  it "still analyzes an explicitly named file under lib" do
    temp_dir do |dir|
      path = File.join(dir, "lib", "dep.cr")
      Dir.mkdir_p(File.dirname(path))
      File.write(path, "x = [3, 1].sort.first\n")
      runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
      runner.collect_files_for_test([path]).size.should eq(1)
    end
  end

  it "keeps config ignore patterns working" do
    temp_dir do |dir|
      path = File.join(dir, "generated", "a.cr")
      Dir.mkdir_p(File.dirname(path))
      File.write(path, "x = [3, 1].sort.first\n")
      config = Catalyst::Config.from_yaml(<<-YAML)
        severity: warning
        format: terminal
        rules: {}
        ignore: ["**/generated/**"]
        paths: []
        YAML
      runner = Catalyst::Runner.new(config, Catalyst::Options.new)
      runner.collect_files_for_test([dir]).should be_empty
    end
  end

  it "normalizes Windows-style separators in a directory argument" do
    temp_dir do |dir|
      path = File.join(dir, "src", "a.cr")
      Dir.mkdir_p(File.dirname(path))
      File.write(path, "x = [3, 1].sort.first\n")
      windows_dir = dir.gsub("/", "\\")
      runner = Catalyst::Runner.new(full_config, Catalyst::Options.new)
      files = runner.collect_files_for_test([windows_dir])
      files.size.should eq(1)
      files.first.should contain("a.cr")
    end
  end
end
