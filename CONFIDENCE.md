# Rule confidence and evidence

Confidence is a qualitative label, not a probability. `high` means the reported shape is an exact AST/source fact with no same-file inference needed for the finding. `medium` means the rule relies on a local heuristic — same-file assignments, loop context, receiver tracking, or a close/ensure scan. `low` means the shape alone has a common correct alternative nearby, so the finding is a prompt to check, not a defect claim. No rule claims to prove a runtime property such as input size, cache cardinality, object retention, or actual RSS.

The `Confidence` column shows the confidence attached to the typical finding. A rule can lower it for a specific shape; those cases are called out in the basis column.

| Rule | Default | Severity | Confidence | Basis |
|------|---------|----------|------------|-------|
| CAT-001 | default | warning | high | AST fact: exact `sort.first` / `sort.last` chain; the rewrite is an AST span. |
| CAT-002 | default | warning | high | AST fact: `map` block immediately followed by `sum`. |
| CAT-003 | default | warning | medium | Local heuristic: matches `select` and `reject` on the same receiver spelling in one method. |
| CAT-004 | default | warning | medium | Local heuristic: receiver proven to be an array by same-file assignments and a loop context. |
| CAT-005 | default | warning | medium | Local heuristic: receiver built/used as an array in this file and shifted/unshifted in a loop. |
| CAT-006 | default | warning | high (low for a mutating block) | AST fact for the call shape; a mutation scan in the block lowers it to low and removes the fix. |
| CAT-007 | default | info | high | AST fact: `reverse.each` with no arguments or block on `reverse`. |
| CAT-008 | default | warning | high | AST fact: `select`/`filter` with a 0/1-argument block followed by `first`/`first?`. |
| CAT-009 | default | warning | medium | Local heuristic: the counter shape is recognized from the `group_by` and `map` chain. |
| CAT-010 | default | warning | medium | Local heuristic: a String local is concatenated inside a loop. |
| CAT-012 | default | warning | high | AST fact: `JSON.parse(...).as_h` / `.as_a` chain. |
| CAT-013 | default | error | medium | Local heuristic: a constructor with no block and no same-method `close`/`ensure`/`at_exit`; a release in a helper can be missed. |
| CAT-014 | opt-in | warning | medium in a loop; low for a one-off read | Runtime assumption: whether the input is large or config-sized is not in the source. |
| CAT-015 | opt-in | info | medium | Runtime assumption: struct versus class depends on the value's lifetime and copying cost. |
| CAT-016 | default | info | medium | AST fact for the union size; the threshold is a policy choice, not a measured cost. |
| CAT-017 | opt-in | info | medium | Runtime assumption: the program's timezone and whether local time is intended. |
| CAT-018 | default | info | medium | Local heuristic: a String local is matched in a boolean context. |
| CAT-020 | default | info | medium | AST fact: `IO::Memory.new` followed by `.to_s` / `.to_string`. |
| CAT-021 | default | warning | medium | Local heuristic: a Hash local is recognized by same-file assignment; `values.each` is an AST fact. |
| CAT-022 | default | warning | high | AST fact: `shuffle.first` with no arguments. |
| CAT-023 | default | info | medium | Local heuristic: a String local is recognized by same-file assignment; the one-character literal is an AST fact. |
| CAT-025 | default | info | low | Local heuristic: a bare `File.open` without a same-method close; callers often close it elsewhere. |
| CAT-026 | default | warning | medium | Local heuristic: `Dir.open` without a block or same-method close. |
| CAT-027 | default | warning | medium | Local heuristic: `Tempfile.new` without a block or same-method close. |
| CAT-028 | default | warning | medium | Local heuristic: `HTTP::Client` without a block or same-method close. |
| CAT-029 | default | warning | medium | Local heuristic: `DB.open` without a block or same-method close. |
| CAT-030 | default | info | high | AST fact: `keys.includes?`. |
| CAT-031 | default | info | high | AST fact: `values.includes?`. |
| CAT-032 | default | info | medium | AST fact: `split` followed by `first` or `[0]`; the limit suggestion is more specific than the AST alone. |
| CAT-033 | default | info | medium | Local heuristic: the two-call chain is recognized, and a side-effect scan decides whether the advice applies. |
| CAT-034 | default | info | medium | AST fact: `each_with_index` followed by `map`. |
| CAT-035 | default | info | high | AST fact: `split("")` or `chars.each`. |
| CAT-037 | default | info | medium | Local heuristic: resolves the receiver against this file's declarations and checks for a block overload; an external logger can look identical. |
| CAT-038 | opt-in | info | medium | Runtime assumption: the loop suggests a size, but the final cardinality is a runtime fact. |
| CAT-039 | default | info | high | AST fact: a literal `Regex.new`/`Regex.compile` in a constant-legal scope. |
| CAT-041 | default | info | medium | Local heuristic: tracks loop-rebound locals to decide whether a literal `URI.parse`/`Time.parse` can be hoisted. |
| CAT-042 | default | info | medium | Runtime assumption: `sleep(0)` and `Fiber.yield` both yield, but their scheduler paths differ. |
| CAT-043 | default | info | medium | Local heuristic: `Random.new` is flagged when its result is used immediately; reuse depends on call context. |
| CAT-045 | opt-in | info | medium | Local heuristic: flags generic raises and typed errors no rescue catches in the file or, with `--project`, in the index; expected-failure policy remains a judgement call. |
| CAT-049 | opt-in | info | low | Runtime assumption: a thread is only wrong when a fiber really suffices. |
| CAT-050 | default | info | medium | Runtime assumption: `Fiber.new { }.resume` and `spawn` execute at different scheduler points. |
| CAT-051 | default | warning | medium | Local heuristic: semaphore capacity and send/receive pairing are inferred within one file. |
| CAT-052 | default | warning | medium | Local heuristic: a blocking call inside `spawn` is recognized by name; timeout/limit placement is not proven. |
| CAT-053 | default | warning | medium | Local heuristic: a loop with rescue + sleep is treated as a retry loop, and retrying method names are matched syntactically; `--project` extends the lookup across indexed files. |
| CAT-054 | default | warning | medium | Local heuristic: exact `HTTP::Client.new` path inside a recognized loop; aliases and factories are unresolved. |
| CAT-055 | opt-in | info | low | Runtime assumption: a fixed pause per iteration can be intentional throttling rather than accidental latency. |
| CAT-056 | default | info | low | Local heuristic: process path or same-file helper inside a recognized `map`/`each` block; spawn nesting and helper shape are syntax-only. |
| CAT-057 | opt-in | info | low | Runtime assumption: an untyped/`Exception` rescue body without a logging or raise call may be deliberately silent. |
| CAT-058 | default | warning | medium | AST/local heuristic: receiver is `.message` or a local alias; matching method names are syntax-only. |
| CAT-059 | opt-in | info | low | Runtime assumption: the syntax index misses reflection, macro-generated and external consumers; requires `--project`. |
## Notes

- Opt-in rules are exactly the nine rows marked `opt-in`: CAT-014, CAT-015, CAT-017, CAT-038, CAT-045, CAT-049, CAT-055, CAT-057 and CAT-059.
- `CAT-006` reports high for a read-only block and low for a block that mutates the iterated hash; the latter has no auto-fix.
- `CAT-014` reports medium inside a loop and low for a one-off read, because file size is not visible in the source.
- The resource-leak family (CAT-013, CAT-025, CAT-026, CAT-027, CAT-028, CAT-029) uses the same local `close`/`ensure`/`at_exit` scan; CAT-025 is low because callers frequently close a `File` on another line.
- JSON output includes the confidence field; SARIF does not use it for the result level. Changing a confidence value does not change severity, filtering, or exit codes.
