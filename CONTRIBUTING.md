# Contributing

## Adding a New Rule

1. Pick next available ID from board (CAT-NNN).
2. Create rule file `src/catalyst/rules/<snake_name>.cr`.
3. Create spec file `spec/catalyst/rules/<snake_name>_spec.cr`.
4. Create bench file `bench/cat-NNN/bench_<snake_name>.cr`.
5. Register with `Rule.all << self.new` in the rule file; `src/catalyst.cr` auto-generates requires from `scripts/generate_rules_require.cr` at compile time.
6. Verify: `crystal spec && crystal tool format --check && crystal run bin/ameba.cr -- && crystal run scripts/check_fix_compiles.cr -- --run && crystal build src/catalyst.cr --release -o bin/catalyst`.

## Rule File Template

```crystal
module Catalyst
  module Rules
    class MyNewRule < Rule
      def id : String
        "CAT-NNN"
      end

      def severity : String
        "warning"
      end

      def description : String
        "Short description of the anti-pattern"
      end

      def check(node : Crystal::ASTNode, context : Context) : Array(Result)
        [] of Result
      end

      Rule.all << self.new
    end
  end
end
```

Required methods: `id`, `severity`, `description`, `check`. Register with `Rule.all << self.new` at class load time.

## Spec File Pattern

```crystal
require "../../spec_helper"

module Catalyst
  module Rules
    describe MyNewRule do
      rule = MyNewRule.new

      describe "#check" do
        it "detects the pattern" do
          assert_finding(rule, "code.that.triggers")
        end

        it "ignores optimal code" do
          assert_no_finding(rule, "code.that.is.fine")
        end
      end
    end
  end
end
```

Helpers from `spec_helper.cr`:
- `assert_finding(rule, code, count = 1)` — expects exactly `count` findings
- `assert_no_finding(rule, code)` — expects zero findings

## Bench File Pattern

```crystal
require "benchmark"

[10, 100, 1_000, 10_000, 100_000].each do |n|
  # setup data of size n
  old = Benchmark.measure { /* anti-pattern */ }
  new = Benchmark.measure { /* optimized */ }
  ratio = old.real / new.real
  puts "n=#{n.to_s.ljust(6)}  old=#{old.real.round(6)}s  new=#{new.real.round(6)}s  #{ratio.round(2)}x faster"
end
```

## Code Style

- Run `crystal tool format` before committing.
- No comments in rule/spec/bench code (only doc comments for public API).
- Follow existing conventions: filenames snake_case, class names PascalCase.

## PR Process

1. Branch from the current release branch (`vX.Y.Z`, currently `v0.10.0`). One card = one `feature/*` branch; do not stack feature branches:

   ```
   git checkout v0.10.0
   git pull origin v0.10.0
   git checkout -b feature/<short-description>
   ```

2. Implement rule + spec + bench.
3. Commit with the base branch version in the headline:

   ```
   git add src/catalyst/rules/<name>.cr spec/catalyst/rules/<name>_spec.cr bench/cat-NNN/...
   git commit -m "[0.10.0] Short description"
   ```

4. Push and create PR against the release branch:

   ```
   git push -u origin feature/<short-description>
   gh pr create --base v0.10.0 --fill
   ```

5. PR description template:

   ```
   ## Description

   What this PR adds.

   ## Reproduction

   ```crystal
   # Minimal code that triggers the rule
   ```

   ## Expected output

   ```
   $ catalyst --format terminal src/example.cr
   ... warning output ...
   ```

   ## Performance (macOS ARM, Crystal <version>)

   ```
   n=10:     X.XXx faster
   n=100:    X.XXx
   n=1000:   X.XXx
   n=10000:  X.XXx
   n=100000: X.XXx
   ```

   Run: `crystal run bench/cat-NNN/bench_<rule_name>.cr`

   ## Checklist

   - [ ] Tests pass (`crystal spec`)
   - [ ] Formatting clean (`crystal tool format --check`)
   - [ ] Lint clean (`crystal run bin/ameba.cr --`)
   - [ ] Binary builds (`crystal build src/catalyst.cr --release -o bin/catalyst`)
   - [ ] Branch name follows convention (`feature/<short-description>`)
   ```

## Verification Checklist

- `crystal spec` — all tests pass
- `crystal tool format --check` — formatting clean
- `crystal run bin/ameba.cr --` — no lint issues
- `crystal run scripts/check_fix_compiles.cr -- --run` — every fix compiles
- `crystal build src/catalyst.cr --release -o bin/catalyst` — binary builds

## Precision and corpus checks

Synthetic fixtures live in `spec/fixtures/corpus/`. Run the per-rule report
over them or over any local corpus:

```bash
crystal run scripts/corpus_report.cr -- spec/fixtures/corpus
crystal run scripts/corpus_report.cr -- --all spec/fixtures/corpus
```

With no paths the script scans `src spec bench scripts`. `--all` includes
opt-in rules by passing every registered rule ID to `--rules`. The output is
a table of `rule_id`, finding count, file count and up to two examples.

Precision budget:

- A new default rule must be run over a local anonymized corpus before merge;
  record the rule's finding count and sample shapes in the PR. False positives
  should be fixed by narrowing the rule, not by downgrading it silently.
- Opt-in rules may produce more findings, but the opt-in rationale in README
  must state why the noise cannot be separated by syntax alone.
- Never commit third-party source, real project names, paths, or author
  handles. Describe a corpus as "codebase A/B/C" with file and finding counts
  only; local scratch notes belong in `battle/` or outside the repository.
- Use the report when reviewing CAT-054 and CAT-014 changes, and any future
  retention/memory rule.
