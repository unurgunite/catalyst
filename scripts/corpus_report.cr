require "json"

# Runs bin/catalyst over a corpus and prints findings per rule_id.
#
# Usage:
#   crystal run scripts/corpus_report.cr -- [--all] <path> [path...]
#
# With no paths, scans the repository's own source, specs, benchmarks and
# scripts. `--all` passes every registered rule ID to `--rules`, including
# opt-in rules; the default only runs default-enabled rules. The report is
# meant for local precision/FP checks and anonymized PR summaries: never
# commit third-party paths or names.

all = false
paths = [] of String

ARGV.each do |arg|
  case arg
  when "--all"
    all = true
  when "-h", "--help"
    puts "Usage: crystal run scripts/corpus_report.cr -- [--all] <path> [path...]"
    exit 0
  when "--"
    next
  else
    paths << arg
  end
end

paths = ["src", "spec", "bench", "scripts"] if paths.empty?
binary = "bin/catalyst"

unless File.exists?(binary)
  status = Process.run("crystal", ["build", "src/catalyst.cr", "--release", "-o", binary])
  exit 1 unless status.success?
end

args = ["--format", "json", "--severity", "hint"]

if all
  list = IO::Memory.new
  list_run = Process.run(binary, ["--list-rules"], output: list, error: Process::Redirect::Close)
  unless list_run.success?
    STDERR.puts "corpus_report: catalyst --list-rules failed"
    exit 1
  end
  ids = list.to_s.scan(/CAT-\d{3}/).map(&.[0])
  ids.uniq!
  args << "--rules" << ids.join(",")
end

args.concat(paths)
stdout_buf = IO::Memory.new
stderr_buf = IO::Memory.new
status = Process.run(binary, args, output: stdout_buf, error: stderr_buf)
STDERR.puts stderr_buf.to_s unless stderr_buf.empty?
unless status.success?
  STDERR.puts "corpus_report: catalyst failed (exit #{status.exit_code})"
  exit 1
end

findings = JSON.parse(stdout_buf.to_s).as_a
counts = Hash(String, Int32).new(0)
files = Hash(String, Set(String)).new
examples = Hash(String, Array(String)).new

findings.each do |item|
  rule_id = item["rule_id"].as_s
  file = item["file"].as_s
  line = item["line"].as_i
  counts[rule_id] += 1
  (files[rule_id] ||= Set(String).new) << file
  examples[rule_id] ||= [] of String
  if examples[rule_id].size < 2
    examples[rule_id] << "#{file}:#{line}"
  end
end

finding_files = findings.map(&.["file"].as_s)
finding_files.uniq!
puts "files_with_findings=#{finding_files.size} findings=#{findings.size}"
puts "rule_id\tcount\tfiles\texamples"
counts.to_a.sort_by { |rule_id, count| {-count, rule_id} }.each do |rule_id, count|
  puts "#{rule_id}\t#{count}\t#{files[rule_id].size}\t#{examples[rule_id].join(", ")}"
end
