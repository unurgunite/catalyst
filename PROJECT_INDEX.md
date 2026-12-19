# Project-wide index (spike)

`--project` builds a small syntax-level index of the scanned files before
per-file analysis. It is **off by default**: the normal run stays per-file
and pays nothing for this mode.

```bash
catalyst --project src/
```

The index is intentionally not a type system. It records:

- scanned files and local `require` edges (relative requires are resolved
  and followed, so naming one entry file can still reach its imports);
- raw require strings, including stdlib and shard requires (kept, not read);
- declared module/class names, `def` definitions with their owner type,
  block argument and retry-loop shape, assigned constants, getter/property/
  private-method declarations, rescued exception types, and syntactic `Path`,
  call and ivar references that mention a name.

Unreadable or unparsable files are skipped and listed in `skipped`; the rest
of the project still analyzes, and per-file behavior is unchanged.

## Current consumer

CAT-037 (`logging_block`) uses the index for cross-file logger resolution: a
block-taking `info`/`warn`/... overload declared in another indexed file is
now enough to flag an interpolated call, and a project type named `Log`
stops a bare `Log` call from being treated as the stdlib logger. That one
cross-file spec failed before the index existed and passes in project mode:

```crystal
# logger.cr
module App
  module Log
    def self.info(message : String, &)
      yield
    end
  end
end

# app.cr
require "./logger"
name = "x"
App::Log.info("hello #{name}")
```

Default mode stays silent on `app.cr`; `catalyst --project app.cr` reports
CAT-037.

CAT-053 (`retry_amplification`) also reads the index: a retrying method is one
whose body has a loop containing a rescue clause and a `sleep` backoff, and
`--project` lets a call inside another retry loop resolve that method across
indexed files. Without `--project`, the lookup stays within the current file.

## Measurements

macOS ARM, Crystal 1.22.3, release build, median of 3 runs. The repository
target is `src spec bench scripts`; corpus A is a local anonymized Crystal
project (1135 `.cr` files, paths withheld).

| Target | Mode | Findings | Wall | Peak RSS |
|--------|------|----------|------|----------|
| repository | default | 34 | 0.08 s | 8.7 MiB |
| repository | `--project` | 34 (identical) | 0.09 s | 8.8 MiB |
| corpus A | default | 30 | 1.15 s | 20.7 MiB |
| corpus A | `--project` | 30 (identical) | 1.17 s | 27.5 MiB |

Project mode indexes each file, then drops the parsed AST and lets the
analysis pass parse the source again. Keeping only the syntax index metadata
costs about 7 MiB extra peak RSS on corpus A instead of retaining every AST,
and wall time stays close to default mode. That is why the mode is not the
default.

## Known limits

- Syntax only: no type inference, overload resolution across method calls,
  macro expansion, or compile-time conditions affect the index.
- `require` is resolved only for literal relative paths (`./`, `../`).
  Dynamic/computed requires, stdlib requires and external shard sources are
  not indexed.
- An incomplete scan set degrades gracefully: cross-file facts are simply
  absent rather than producing errors or guessed findings.
- CAT-045 uses the indexed rescued types to avoid flagging a typed error
  caught in another file, and CAT-059 uses the declaration/reference metadata
  to report unused getters, constants, properties and private methods.
  CAT-037, CAT-045, CAT-053 and CAT-059 are the current index consumers.
