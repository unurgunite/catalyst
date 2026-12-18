require "file_utils"
require "compiler/crystal/syntax"

module Catalyst
  # # Collects source files, parses with `Crystal::Parser`, dispatches AST to rules.
  class Runner
    @rules : Array(Rule)
    @type_mode : TypeMode? = nil
    @project_index : ProjectIndex? = nil
    # # Number of files that could not be read or parsed on the last run.
    # # Non-zero means the result set may be incomplete, so `--ci` must not
    # # report success on it.
    getter errors : Int32 = 0

    # # Initialize with config and CLI options. Loads active rules.
    # # Diagnostics go to `io` so tests can read them; the CLI passes STDERR.
    def initialize(@config : Config, @options : Options, @io : IO = STDERR)
      @rules = load_rules
      @type_mode = TypeMode.new if @options.type_mode?
    end

    # # Process all paths and return findings.
    def run(paths : Array(String)) : Array(Result)
      @errors = 0
      effective_paths = paths.empty? ? @config.paths : paths
      files = collect_files(effective_paths)
      @project_index = ProjectIndex.build(files) if @options.project?
      results = [] of Result
      sources = {} of String => Array(String)

      files.each do |file|
        findings = analyze_file(file, sources)
        results.concat(findings) if findings
      end

      finish(results, sources)
    end

    # # Analyze an in-memory source (used by the LSP server). A syntax
    # # error returns an empty result set so editor buffers mid-edit do not
    # # crash the server.
    def analyze_source(file : String, source : String) : Array(Result)
      lines = source.lines
      results = parse_file(file, source, lines)
      apply_severity_overrides(results)
      suppress_inline(results, {file => lines})
    rescue Crystal::SyntaxException
      [] of Result
    end

    # # Analyze one file and record its lines for inline suppression.
    ##
    # # Returns nil when the file could not be read or parsed; the error is
    # # already counted and reported.
    private def analyze_file(file : String, sources : Hash(String, Array(String))) : Array(Result)?
      source = File.read(file)
      lines = source.lines
      sources[file] = lines
      ast = @project_index.try(&.ast_for(file))
      parse_file(file, source, lines, ast)
    rescue ex : Crystal::SyntaxException
      report_error("parse error in #{file}", ex.message)
    rescue ex : File::Error | IO::Error
      report_error("cannot read #{file}", ex.message)
    end

    private def parse_file(file : String, source : String, lines : Array(String),
                           ast : Crystal::ASTNode? = nil) : Array(Result)
      @rules.each(&.setup(file, source))
      context = Context.new(file, source, lines, @type_mode, @project_index)
      visitor = Visitors::FileVisitor.new(@rules, context)
      (ast || Crystal::Parser.new(source).parse).accept(visitor)
      visitor.results
    end

    # # A file that could not be analyzed makes the result set incomplete.
    private def report_error(what : String, message : String?) : Nil
      @errors += 1
      @io.puts "catalyst: #{what}: #{message}"
    end

    # # Top-level directories treated as vendored dependencies. They are
    # # skipped when a directory argument is scanned unless `--include-deps`
    # # is set, so a project-root run does not report code nobody owns.
    DEFAULT_EXCLUDED_DIRS = {"lib", "vendor", "build"}

    # # Apply the post-analysis pipeline: severity, suppression, baseline, fixes.
    private def finish(results : Array(Result), sources : Hash(String, Array(String))) : Array(Result)
      apply_severity_overrides(results)
      results = suppress_inline(results, sources)
      results = apply_baseline(results)
      apply_fixes(results) if @options.fix? || @options.dry_run?
      results
    end

    # # Write the baseline when asked, then keep only findings not in it.
    private def apply_baseline(results : Array(Result)) : Array(Result)
      if update_path = @options.update_baseline
        count = Baseline.write(update_path, results)
        @io.puts "catalyst: wrote #{count} findings to #{update_path}"
      end

      baseline_path = @options.update_baseline || @options.baseline
      return results unless baseline_path

      Baseline.new_findings(results, Baseline.load(baseline_path))
    end

    # # Drop findings silenced by `# catalyst:disable` comments placed
    # # on the finding's line or the line directly above it. A bare
    # # directive silences all rules; otherwise it lists rule IDs.
    private def suppress_inline(results : Array(Result), sources : Hash(String, Array(String))) : Array(Result)
      results.reject do |result|
        lines = sources[result.file]? || [] of String
        suppressed?(lines, result)
      end
    end

    private def suppressed?(lines : Array(String), result : Result) : Bool
      [result.line, result.line - 1].each do |lineno|
        next if lineno < 1 || lineno > lines.size
        if match = lines[lineno - 1].match(/#\s*catalyst:disable\b(.*)$/)
          ids = match[1].split(/[\s,]+/).reject(&.empty?)
          return true if ids.empty? || ids.includes?(result.rule_id)
        end
      end
      false
    end

    private def apply_fixes(results : Array(Result)) : Nil
      fixable = results.select(&.fixable?)
      if fixable.empty?
        @io.puts "catalyst: nothing to fix" if @options.fix? || @options.dry_run?
        return
      end

      fixable.group_by(&.file).each { |file, file_results| fix_file(file, file_results) }
    end

    private def fix_file(file : String, file_results : Array(Result)) : Nil
      source = File.read(file)
      updated = rewrite(source, file, file_results)

      if updated == source
        @io.puts "catalyst: no changes for #{file}"
      elsif problem = parse_problem(updated)
        @io.puts "catalyst: skipped unsafe fix in #{file} — result would not parse: #{problem}"
      elsif @options.dry_run?
        @io.puts "catalyst: would fix #{file}"
      else
        write_fix(file, updated)
      end
    end

    # # Write the rewritten file, keeping an existing backup untouched.
    private def write_fix(file : String, updated : String) : Nil
      backup = "#{file}.bak"
      if File.exists?(backup)
        @io.puts "catalyst: backup #{backup} already exists — left untouched"
      else
        File.copy(file, backup)
      end

      File.write(file, updated)
      @io.puts "catalyst: fixed #{file} (backup: #{backup})"
    end

    # # Pending edit with absolute character offsets into the source.
    private struct PendingEdit
      getter result : Result
      getter start_index : Int32
      getter end_index : Int32
      getter replacement : String

      def initialize(@result : Result, @start_index : Int32, @end_index : Int32, @replacement : String)
      end
    end

    # # Apply every non-overlapping edit to the original source. Edits are
    # # sorted by their start offset, then applied from the end so earlier
    # # offsets stay valid. A span edit supports several fixes on one line
    # # and a multi-line range; a legacy whole-line replacement still works.
    private def rewrite(source : String, file : String, file_results : Array(Result)) : String
      edits = collect_edits(source, file, file_results)
      apply_edits(source, file, edits)
    end

    # # Turn findings into absolute source ranges. Invalid ranges and
    # # overlapping ranges are reported and dropped rather than guessed at.
    private def collect_edits(source : String, file : String, file_results : Array(Result)) : Array(PendingEdit)
      starts = line_starts(source)
      edits = [] of PendingEdit

      file_results.each do |result|
        if edit = result.fix_edit
          add_fix_edit(edits, source, file, starts, result, edit)
        elsif replacement = result.fix_replacement
          add_legacy_edit(edits, source, file, starts, result, replacement)
        end
      end

      reject_overlaps(edits, file)
    end

    # # Remember the character offset where each line starts. Counting
    # # characters keeps spans correct for UTF-8 text; CRLF endings are
    # # preserved because the edit never covers a newline.
    private def line_starts(source : String) : Array(Int32)
      starts = [0]
      source.each_char_with_index do |char, index|
        starts << index + 1 if char == '\n'
      end
      starts
    end

    private def add_fix_edit(edits : Array(PendingEdit), source : String, file : String,
                             starts : Array(Int32), result : Result, edit : FixEdit) : Nil
      indexes = edit_offsets(source, starts, edit)
      unless indexes
        skip_edit(result, file, "invalid fix span")
        return
      end

      start_index, end_index = indexes
      add_edit(edits, source, result, start_index, end_index, edit.replacement)
    end

    # # Absolute character offsets for a valid edit, or nil when its lines,
    # # columns or ordering do not describe a real span in `source`.
    private def edit_offsets(source : String, starts : Array(Int32), edit : FixEdit) : {Int32, Int32}?
      return nil unless edit.valid?
      start_index = offset_for(starts, edit.start_line, edit.start_column)
      end_index = offset_for(starts, edit.end_line, edit.end_column + 1)
      return nil unless start_index && end_index
      return nil unless end_index > start_index && end_index <= source.size
      return nil unless within_lines?(source, starts, edit.start_line, edit.end_line, start_index, end_index)

      {start_index, end_index}
    end

    # # Legacy rules replace the whole line. Convert that to one range so
    # # the same overlap and ordering code handles it.
    private def add_legacy_edit(edits : Array(PendingEdit), source : String, file : String,
                                starts : Array(Int32), result : Result, replacement : String) : Nil
      line = result.line
      unless line >= 1 && line <= starts.size
        skip_edit(result, file, "invalid line")
        return
      end

      start_index = starts[line - 1]
      line_end = line < starts.size ? starts[line] : source.size
      content_end = line_content_end(source, start_index, line_end)
      add_edit(edits, source, result, start_index, content_end, replacement)
    end

    private def add_edit(edits : Array(PendingEdit), source : String, result : Result,
                         start_index : Int32, end_index : Int32, replacement : String) : Nil
      # A fix that rewrites the same text is a no-op, not a reason to save
      # the file or create a backup.
      return if source[start_index...end_index] == replacement

      edits << PendingEdit.new(result, start_index, end_index, replacement)
    end

    private def offset_for(starts : Array(Int32), line : Int32, column : Int32) : Int32?
      return nil if line < 1 || line > starts.size || column < 1

      starts[line - 1] + column - 1
    end

    # # The span must start and end on the requested lines, not merely have
    # # offsets that happen to be inside them.
    private def within_lines?(source : String, starts : Array(Int32), start_line : Int32,
                              end_line : Int32, start_index : Int32, end_index : Int32) : Bool
      return false if start_index < line_content_start(starts, start_line)
      return false if start_index > line_content_end_for(source, starts, start_line)
      return false if end_index < line_content_start(starts, end_line)
      return false if end_index > line_content_end_for(source, starts, end_line)

      true
    end

    private def line_content_start(starts : Array(Int32), line : Int32) : Int32
      starts[line - 1]
    end

    private def line_content_end_for(source : String, starts : Array(Int32), line : Int32) : Int32
      start_index = starts[line - 1]
      line_end = line < starts.size ? starts[line] : source.size
      line_content_end(source, start_index, line_end)
    end

    # # End offset of a line's text, excluding the CR/LF terminator.
    private def line_content_end(source : String, start_index : Int32, line_end : Int32) : Int32
      content_end = line_end
      content_end -= 1 if content_end > start_index && source[content_end - 1] == '\n'
      content_end -= 1 if content_end > start_index && source[content_end - 1] == '\r'
      content_end
    end

    # # Keep the first edit in source order and drop any later range that
    # # overlaps it. A dropped edit gets a diagnostic instead of a partial
    # # rewrite that could change the program.
    private def reject_overlaps(edits : Array(PendingEdit), file : String) : Array(PendingEdit)
      kept = [] of PendingEdit
      last_end = 0
      edits.sort_by! { |edit| {edit.start_index, edit.end_index} }
      edits.each do |edit|
        if edit.start_index < last_end
          skip_edit(edit.result, file, "overlapping fix")
          next
        end
        kept << edit
        last_end = edit.end_index
      end
      kept
    end

    private def apply_edits(source : String, file : String, edits : Array(PendingEdit)) : String
      updated = source
      edits.sort_by! { |edit| -edit.start_index }
      edits.each do |edit|
        updated = updated[0...edit.start_index] + edit.replacement + updated[edit.end_index..]
      end
      updated
    end

    private def skip_edit(result : Result, file : String, reason : String) : Nil
      @io.puts "catalyst: skipped #{result.rule_id} at #{file}:#{result.line} — #{reason}"
    end

    # # Test seam: apply source edits without writing anything to disk.
    def rewrite_for_test(source : String, results : Array(Result)) : String
      rewrite(source, "test.cr", results)
    end

    # Returns a parse error message, or nil when `source` parses cleanly.
    private def parse_problem(source : String) : String?
      Crystal::Parser.new(source).parse
      nil
    rescue ex : Crystal::SyntaxException
      ex.message
    end

    private def collect_files(paths : Array(String)) : Array(String)
      files = [] of String
      paths.each { |path| expand_path(path, files) }
      files = dedupe(files)
      files.reject! { |file| ignored?(file) }
      files.sort!
      files
    end

    # # Add every `.cr` file under one path argument to `files`.
    ##
    # # Forward slashes only: `Dir.glob` treats backslashes as escapes, so
    # # Windows paths must be normalized first. No `File.join` either — it
    # # would reintroduce a backslash separator on Windows.
    private def expand_path(path : String, files : Array(String)) : Nil
      normalized = path.gsub("\\", "/")
      if File.directory?(normalized)
        Dir.glob("#{normalized}/**/*.cr").each do |file|
          next if default_excluded?(file, normalized)
          files << file
        end
      elsif File.file?(normalized) && normalized.ends_with?(".cr")
        files << normalized
      else
        # A typo'd path would otherwise shrink the file list silently and
        # produce a clean exit 0 on code that was never analyzed.
        @io.puts "catalyst: no such file or directory: #{path}"
        @errors += 1
      end
    end

    private def ignored?(file : String) : Bool
      normalized = file.gsub("\\", "/")
      @config.ignore.any? { |pattern| File.match?(pattern.gsub("\\", "/"), normalized) }
    end

    # # A directory scan skips a vendored dependency unless the caller asked
    # # for it. An explicit file argument is always analyzed: naming the file
    # # is a stronger request than naming its parent directory.
    private def default_excluded?(file : String, root : String) : Bool
      return false if @options.include_deps?
      relative_to(file, root).split('/').any? { |segment| DEFAULT_EXCLUDED_DIRS.includes?(segment) }
    end

    private def relative_to(file : String, root : String) : String
      normalized_file = file.gsub("\\", "/")
      normalized_root = root.gsub("\\", "/")
      normalized_root = normalized_root[0...-1] if normalized_root.ends_with?("/") && normalized_root.size > 1
      prefix = "#{normalized_root}/"
      normalized_file.starts_with?(prefix) ? normalized_file[prefix.size..] : normalized_file
    end

    # # Build the active rule list from defaults, CLI allow/deny lists and
    # # config overrides. Opt-in rules are reachable through both `--rules`
    # # and `rules: {CAT-XXX: {enabled: true}}`.
    # # Test seam: `collect_files` is private but the de-duplication rule is
    # # exactly what regressed on Windows, so specs assert it directly.
    def collect_files_for_test(paths : Array(String)) : Array(String)
      collect_files(paths)
    end

    # # Drop repeated files, keeping the first spelling of each.
    # # `File.same?` compares the underlying file, so separator style, `.`
    # # segments and (on Windows) casing do not create duplicates. It raises
    # # for paths that no longer exist, hence the fallback to spelling.
    private def dedupe(files : Array(String)) : Array(String)
      kept = [] of String
      files.each do |file|
        duplicate = kept.any? { |other| same_file?(file, other) }
        kept << file unless duplicate
      end
      kept
    end

    # # `File.same?` raises for a path that vanished between glob and here.
    private def same_file?(one : String, two : String) : Bool
      File.same?(one, two)
    rescue
      one == two
    end

    private def load_rules : Array(Rule)
      rules = Rule.all.select(&.enabled_by_default?)
      rules = apply_allowlist(rules)
      rules = apply_denylist(rules)
      rules = apply_config_rules(rules)
      configure_rules(rules)
      rules
    end

    # # `--rules` replaces the default set with exactly the named rules.
    private def apply_allowlist(rules : Array(Rule)) : Array(Rule)
      return rules unless allowlist = @options.rules

      wanted = allowlist.map(&.strip).reject(&.empty?).to_set
      # Compare against every registered rule, not just default-on ones,
      # otherwise `--rules CAT-038` warns "unknown" and then yields nothing.
      (wanted - Rule.all.map(&.id).to_set).each do |id|
        @io.puts "catalyst: warning: unknown rule #{id} in --rules"
      end
      Rule.all.select { |rule| wanted.includes?(rule.id) }
    end

    private def apply_denylist(rules : Array(Rule)) : Array(Rule)
      return rules unless denylist = @options.ignore

      denied = denylist.map(&.strip).reject(&.empty?).to_set
      rules.reject { |rule| denied.includes?(rule.id) }
    end

    # # A config entry can switch a rule off or re-add an opt-in rule.
    private def apply_config_rules(rules : Array(Rule)) : Array(Rule)
      @config.rules.each do |id, rule_config|
        if rule_config.enabled?
          if rule = Rule.all.find { |candidate| candidate.id == id }
            rules << rule unless rules.any? { |active| active.id == id }
          end
        else
          rules.reject! { |rule| rule.id == id }
        end
      end
      rules
    end

    private def configure_rules(rules : Array(Rule)) : Nil
      rules.each do |rule|
        params = @config.rules[rule.id]?.try(&.params)
        rule.configure(params) if params
      end
    end

    private def apply_severity_overrides(results : Array(Result)) : Nil
      overrides = severity_overrides
      return if overrides.empty?

      # NOTE: Result is a struct, so mutate the copy and store it back —
      # `results[i].severity = x` would silently write into a temporary.
      results.map! do |result|
        if override = overrides[result.rule_id]?
          result.severity = override
        end
        result
      end
    end

    private def severity_overrides : Hash(String, String)
      overrides = {} of String => String
      @config.rules.each do |id, rule_config|
        if severity = rule_config.severity
          overrides[id] = severity
        end
      end
      overrides
    end
  end
end
