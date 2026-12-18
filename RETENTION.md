# Retention and backpressure candidates

This is a decision record, not a rule list. Static analysis cannot prove
cache cardinality, queue growth, object lifetime, or the existence of
backpressure: those are runtime properties. Every candidate below was
checked for the narrow question "what does the syntax actually prove?" and
none was accepted as a new default rule for v0.12.0.

The existing rules already cover the parts that are decidable:

- CAT-013 / CAT-025 / CAT-026 / CAT-027 / CAT-028 / CAT-029 report an
  unclosed resource handle when a local `close`/`ensure`/`at_exit` scan finds
  no release.
- CAT-014 (opt-in) reports whole-input reads and looped `gets_to_end`;
  whether the input is config-sized is not in the source.
- CAT-038 (opt-in) reports a loop-filled collection without a capacity hint.
- CAT-051 reports a semaphore-bounded fan-out whose product exceeds 1000.
- CAT-052 reports a blocking call inside a `spawn` worker.
- CAT-054 reports `HTTP::Client.new` inside a loop.

## Candidate table

| Candidate | What the AST proves | What remains a runtime assumption | Pessimistic false positive | Decision |
|-----------|---------------------|-----------------------------------|----------------------------|----------|
| UnboundedCache | A container is created and memoized; no eviction call is visible in the same method | Key cardinality, TTL policy, and whether the process is short-lived | A finite known key set (regions, enum values) or a cache emptied by a shutdown hook | Defer. A syntax-only "no eviction" rule would flag correct bounded caches. |
| UnboundedQueue | A `Channel`/`Queue` is created without a capacity argument | Producer rate, consumer rate, backpressure policy, and whether the queue is a completion signal | A fixed producer and one consumer, or a channel used only for a join | Defer. Capacity syntax does not imply unbounded growth. |
| WholeInputMaterialization | `File.read`, `gets_to_end`, or another whole-input method appears | Input size, whether the file is a config, and whether streaming fits the API | A small config read, a fixture, or a method whose return type is `String` | Keep as opt-in CAT-014. Do not promote to default. |
| RetainedMemory / missing release | A constructor without a block and no local close/ensure | Ownership transfer, release in a helper, or a process-lifetime singleton | A factory returning the handle, a pool, or a close in a called method | Covered by the resource-leak family. Do not add a second rule. |
| BackpressureMissing | A producer loop and a consumer loop exist in the same file | Whether the queue/channel has a bound, and whether the consumer keeps up | A bounded channel, a fixed producer, or an explicit `select` timeout | Defer; overlaps CAT-051 and needs the same runtime evidence. |
| SpawnPerElement | `spawn` appears inside a loop over a collection | Collection size, worker pool size, and whether the loop is bounded | A small fixed array, or a semaphore-guarded loop | Covered by CAT-051 where the bound is visible; no new default rule. |
| RetryBurst / retry amplification | A retry loop calls a network/DB operation | Retry count, backoff, idempotency, and timeout policy | A bounded retry with a fixed small count and explicit backoff | Defer. Cannot prove a harmful burst from a loop alone. |
| CacheStampede | Concurrent callers compute the same key | Synchronization, request rate, and cache fill time | A single-threaded script or a pre-warmed cache | Defer. Needs concurrency and timing, which are runtime facts. |

## Why no candidate was accepted

A rule is acceptable only when a reproducible false-positive budget can be
stated and the message does not imply a runtime guarantee. For the
candidates above, the syntax identifies a container or a loop but not its
bound, lifetime, or producer/consumer relationship. Adding a default rule
would trade a real defect signal for guesses.

The repository's own historical corpus passes are consistent with this:
whole-input, cache, queue and fan-out patterns are common in scripts and
tests where the "unbounded" shape is correct. The existing opt-in rules keep
the advice available without turning those cases into default noise.

## What would change the decision

- A committed, reproducible fixture where the same syntax is always wrong,
  not merely suspicious.
- A measured false-positive budget on a local anonymized corpus.
- A message that names the assumption explicitly, for example "assumes this
  cache grows without eviction", and an opt-in default.
- For a rule that promises a memory benefit, a before/after benchmark of the
  rewrite. Catalyst does not promise a specific RSS target such as 15 MB.

Until then: no new retention/backpressure rule, no default cache/queue rule,
and no claim that static analysis guarantees the absence of leaks or a
bounded RSS.
