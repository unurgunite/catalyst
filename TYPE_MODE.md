# Compiler-backed type mode (spike)

`--type-mode` is an experimental, opt-in adapter that asks the Crystal
compiler for the type of a receiver when same-file inference is not enough.
It is **off by default** and the normal run never spawns a compiler process.

```bash
catalyst --type-mode src/
```

## API investigation

Crystal's parser (`Crystal::Parser`, already used by Catalyst) is available as
a stable require. The compiler itself is not a library API:

- `require "compiler/crystal/compiler"` from an external program fails in
  this environment (Crystal 1.22.3) because it pulls compiler build-time
  constants (`undefined constant LibLLVM::IS_LT_170`), and its `Program` /
  `Compiler` types track compiler internals rather than a public contract.
- The `crystal` CLI ships tools that do semantic work through a supported
  interface. `crystal tool context FILE -c FILE:LINE:COL -f json` returns the
  local variable types visible at a cursor as JSON, for example:

```json
{"status":"ok","message":"1 possible context found","contexts":[{"list":"Array(Int32)","set":"Set(Int32)","items":"Array(Int32)","i":"Int32"}]}
```

The spike uses that CLI (no new dependencies; `crystal` must be on `PATH` or
pointed to by the `CRYSTAL` environment variable). Verified locally on
Crystal 1.22.3; versions 1.20 and 1.21 were not installed in this
environment, so the adapter treats any non-zero exit, malformed JSON or
missing binary as "no type information" and degrades to the per-file rule.

## Prototype scope

Only CAT-004 (`Array#include?` in loops) consumes type mode. When CAT-004
finds an `includes?` call on a receiver that same-file `LocalScope` cannot
prove is an array, it asks the compiler for the receiver's type at that line
and column. Only `Array`/`Array(...)` types are accepted; `Set(...)` and
other types stay silent.

Concrete case that currently misses and passes with type mode:

```crystal
def build_list
  [1, 2, 3]
end

def build_set
  Set{1, 2, 3}
end

list = build_list
set = build_set
items = [1, 2]
items.each do |i|
  list.includes?(i)
  set.includes?(i)
end
```

Default CAT-004 is silent because `list` is assigned from a call rather than
an array literal. `catalyst --type-mode fixture.cr` reports CAT-004 at line
13; the `Set` receiver on the next line is not reported.

## Measurements

macOS ARM, Crystal 1.22.3, release build, `/usr/bin/time -l`:

| Target | Mode | Time | Peak RSS | Notes |
|--------|------|------|----------|-------|
| fixture above | default | 0.01 s | 4.7 MiB | 0 findings |
| fixture above | `--type-mode` | 0.44 s | 224.0 MiB | CAT-004 added; includes two `crystal tool context` runs |
| single `crystal tool context` query | — | 0.22 s | 223.7 MiB | compiler frontend startup |
| repository (`src spec bench scripts`) | default | 0.08 s | 7.7 MiB | 34 findings |
| repository | `--type-mode` | 1.52 s | 224.7 MiB | 36 findings (two new CAT-004) |

The compiler process dominates both time and memory: one query costs about
0.22 s and ~224 MiB RSS, and type mode pays that per ambiguous call (cached
per exact file/line/column). This is far above Catalyst's per-file run and
does not fit the zero-runtime-dependency, fast-default workflow.

## Decision

Keep type mode as an opt-in spike only; do not enable it by default and do
not wire it into more rules yet. Revisit only if a stable in-process compiler
API becomes available or if a batched tool invocation can amortize the
process cost across many queries on a real corpus.

## Known limits

- Requires a working `crystal` toolchain at analysis time; output format and
  availability can vary by Crystal version.
- Only local variable receivers are queried, and only CAT-004 consumes the
  result.
- Sources that do not compile (missing shards, macros, generated files)
  return no type information; the rule falls back silently to its AST check.
- LSP UTF-16 position encoding is unrelated; this mode uses file/line/column
  as supplied to the CLI.
