# Catalyst

Static performance analysis for Crystal.

Detects allocation anti-patterns, algorithmic complexity issues, and resource leaks before they reach production. Like
Fasterer for Crystal.

* [Catalyst](#catalyst)
    * [Installation](#installation)
    * [CI and editor integration](#ci-and-editor-integration)
    * [Usage](#usage)
    * [Configuration](#configuration)
    * [Rules](#rules)
    * [Confidence](#confidence)
    * [Type mode](#type-mode)
    * [Project index](#project-index)
    * [Language server](#language-server)
    * [Memory, GC and fibers](#memory-gc-and-fibers)
    * [Development](#development)
    * [License](#license)

## Installation

```bash
git clone https://github.com/unurgunite/catalyst
cd catalyst
crystal build src/catalyst.cr --release -o bin/catalyst
```

## CI and editor integration

### GitHub Action

```yaml
- uses: unurgunite/catalyst@v0.15.0
  with:
    paths: src/
    args: --ci --severity warning
```

The action downloads the matching release binary for the runner (Linux x64,
macOS arm64/x64, Windows x64) and runs Catalyst. Pass
`args: --ci --format sarif` with `output: catalyst.sarif` to write a SARIF
file for `github/codeql-action/upload-sarif`; use `if: always()` on the upload
step because `--ci` exits `1` when findings exist.

### Pre-commit

```yaml
repos:
  - repo: https://github.com/unurgunite/catalyst
    rev: v0.15.0
    hooks:
      - id: catalyst
```

The hook runs Catalyst with `--ci` on staged `.cr` files. It uses a `catalyst`
binary on `PATH` when present; otherwise it builds one from the hook checkout
with Crystal.

### Baseline workflow

Record existing debt once and gate only on new findings:

```bash
catalyst --update-baseline .catalyst-baseline.json src/
git add .catalyst-baseline.json
catalyst --baseline .catalyst-baseline.json --ci src/
```

Baseline keys use file, rule id and message (not line numbers), so moving code
does not turn old debt into new failures. Commit the baseline file with the
project so CI and local runs agree.

## Usage

```bash
# Scan a directory recursively
catalyst src/

# Ask the compiler for ambiguous receiver types (experimental, opt-in)
catalyst --type-mode src/

# Build a syntax-level project index for cross-file facts (experimental)
catalyst --project src/

# Scan the project root, including vendored lib/, vendor/ and build/ trees
catalyst --include-deps .

# Scan specific files
catalyst src/app.cr src/lib.cr

# CI mode — exit code 1 on findings
catalyst --ci src/

# JSON output
catalyst --format json src/

# Only show findings at or above a severity
catalyst --severity error src/

# Apply safe auto-fixes
catalyst --fix src/

# See what --fix would change, without writing
catalyst --fix --dry-run src/

# Enable only specific rules
catalyst --rules CAT-001,CAT-002 src/

# Gate on new findings only (baseline workflow)
catalyst --update-baseline .catalyst-baseline.json src/
catalyst --baseline .catalyst-baseline.json --ci src/

# List all rules
catalyst --list-rules

# Run as an LSP server over stdio (Neovim / VS Code)
catalyst --lsp
```

`--format` and `--severity` override the values from `.catalyst.yml`.

Exit codes: `0` clean, `1` findings in `--ci` mode, `2` configuration or
runtime error.

### Auto-fix safety

`--fix` never writes a file it cannot re-parse: every rewritten file is
parsed before it is saved, and any fix whose result would not parse is
skipped with a diagnostic on STDERR. Fixes are applied as AST-derived source
spans, so two findings on one line can both be fixed and text around the
call is left untouched; a finding whose replacement equals the original text
is treated as a no-op. The original file is copied to
`<file>.bak` **before the first** fix and an existing `.bak` is never
overwritten, so a re-run cannot clobber the only pre-fix copy — delete or
move the `.bak` yourself once you have reviewed the change. Use `--dry-run`
to preview. Diagnostics always go to STDERR, so `--format json` and
`--format sarif` output stays machine-readable on STDOUT.

## Configuration

Create `.catalyst.yml` in project root:

```yaml
severity: warning
format: terminal

rules:
  CAT-001:
    severity: error

ignore:
  - lib/**
  - "**/*_spec.cr"

paths:
  - src/
```

Directory scans skip files under top-level `lib/`, `vendor/` and `build/`
by default: on real projects vendored shards accounted for the large
majority of findings, and none of them are yours to fix. Name a file
explicitly to analyze it anyway, or pass `--include-deps` to include the
vendored trees. `ignore` still applies on top of these defaults.

`**/*_spec.cr` does the same for test files — a spec that opens a socket on
purpose is usually not a leak — though that one is a judgment call, so it is
opt-in rather than built in.

## Rules

All 50 rules are documented in the [Wiki](https://github.com/unurgunite/catalyst/wiki). Numbers are not contiguous: CAT-011, 019, 024, 036, 040, 044, 046, 047 and 048 were removed; those numbers stay reserved so an old `ignore` entry still means what it did.

Nine rules are off by default, because their advice cannot be told apart
from correct code by looking at the source:

| Rule | Why it is off | Turn it on with |
|------|---------------|-----------------|
| CAT-014 | Whether a file is read whole or streamed depends on its size, which is not in the code. On 3166 third-party files all 49 findings were `File.read` on a config, a test fixture, or a method returning `String`. `IO#gets_to_end`/`getb_to_end` is reported only inside loops. | `--rules CAT-014` |
| CAT-015 | Struct versus class is a memory decision that depends on the data's lifetime, which the syntax does not show. | `--rules CAT-015` |
| CAT-017 | Whether local time is wrong depends on how and where the program runs. | `--rules CAT-017` |
| CAT-038 | A capacity hint only pays off when the final size is known, and that is a runtime fact. | `--rules CAT-038` |
| CAT-045 | Whether a `raise` is an expected failure or a bug is a trust-boundary question no syntax answers. | `--rules CAT-045` |
| CAT-049 | A thread is only the wrong choice when a fiber really suffices. | `--rules CAT-049` |
| CAT-055 | A fixed pause in a loop can be intentional throttling, not per-item latency; the syntax cannot tell them apart. | `--rules CAT-055` |
| CAT-057 | A rescue that does not log may intentionally ignore a cleanup failure; whether silence is a bug is runtime intent. | `--rules CAT-057` |
| CAT-059 | Whether a declaration is unused outside the scanned project is invisible to a syntax index; enable with `--project`. | `--project --rules CAT-059` |

Either form works for every one of them; `--rules` re-enables a rule for
one run, a config entry for good:

```yaml
rules:
  CAT-014:
    enabled: true
```

`catalyst --list-rules` marks them with `[opt-in]`. Turning one on does not
lift it above `--severity`: CAT-014 reports `info` outside a loop, so a
default `warning` run still hides it — add `--severity hint` when you want
the full picture.

Quick reference:
```bash
catalyst --list-rules
```

## Confidence

Each finding carries a `low`, `medium`, or `high` confidence label. It is a
statement about the evidence, not a probability: `high` is an exact
AST/source shape, `medium` is a local same-file heuristic, and `low` is a
shape with a common correct alternative. See [CONFIDENCE.md](CONFIDENCE.md)
for the per-rule table and the evidence category behind each value.

## Type mode

`--type-mode` is an experimental opt-in adapter that queries
`crystal tool context` for ambiguous receiver types (currently used by
CAT-004). It is off by default and spawns the Crystal compiler only when
enabled. See [TYPE_MODE.md](TYPE_MODE.md) for the API assessment,
measurements and why it is not the default.

## Project index

`--project` builds an experimental syntax-level index of the scanned files
and local relative `require` targets so rules can resolve cross-file facts,
such as a logger type declared in another file. It is off by default; the
normal per-file run is unchanged. See [PROJECT_INDEX.md](PROJECT_INDEX.md)
for what is indexed, measurements, and limitations.

## Language server

`catalyst --lsp` runs a minimal Language Server Protocol server over stdio:
diagnostics on open/change/close, hover with rule id/severity/suggestion, and
quick fixes for fixable findings whose rewrite still parses. See
[LSP.md](LSP.md) for editor setup (Neovim/VS Code), the smoke test and known
limits.

## Memory, GC and fibers

Static rules can point at likely memory costs, but they cannot measure a
service's RSS. [RETENTION.md](RETENTION.md) records why the cache, queue,
retention and backpressure candidates stay undecided and why none is a
default rule. See [MEMORY.md](MEMORY.md) for practical notes on peak RSS and
`GC_PRINT_STATS`, libgc heap variables (`GC_INITIAL_HEAP_SIZE`,
`GC_MAXIMUM_HEAP_SIZE`), fiber stack reservations, and the memory pressure
behind CAT-010, CAT-014, CAT-020, CAT-038, CAT-051 and CAT-054.

Catalyst itself does not set GC environment variables and makes no promise of a
specific memory footprint such as 15 MB RSS. For runtime retention or heap
growth, profile the service with runtime tools and a workload that matches
production.

## Development

```bash
crystal spec
crystal run bin/ameba.cr --
crystal tool format --check
```

Two things the spec suite cannot check on its own:

```bash
# Apply every fix and compile the result. A fix can emit code that parses
# but does not build, which no assertion in the suite would notice.
crystal run scripts/check_fix_compiles.cr -- --run

# Compile every benchmark under bench/. CI runs this on each push.
for file in bench/cat-*/*.cr; do crystal build --no-codegen "$file"; done
```

## License

MIT
