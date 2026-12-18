# Memory, GC and fibers in Crystal services

Catalyst is a static analyzer. It reads source and reports patterns that
often allocate or retain more than necessary; it does not run your service,
set GC environment variables, or guarantee any particular RSS number (including
a 15 MB target). Use the notes below to measure and investigate memory in the
service itself.

## Measuring a service

- **Peak RSS:** `/usr/bin/time -l <command>` on macOS and
  `/usr/bin/time -v <command>` on Linux print the process's maximum resident
  set size alongside wall time. Take repeated runs and compare medians.
- **GC trace:** on native builds using libgc, `GC_PRINT_STATS=1` prints a
  summary for every collection (freed bytes, heap size, pause information);
  `GC_PRINT_VERBOSE_STATS=1` adds more detail. `GC_LOG_FILE=path` redirects the
  trace away from stderr; `GC_ONLY_LOG_TO_FILE=1` keeps stdout/stderr clean.
- **Heap snapshots:** `GC.stats` exposes `heap_size`, `free_bytes`,
  `unmapped_bytes`, `bytes_since_gc` and `total_bytes` in Crystal's standard
  library; `GC.prof_stats` adds collection details on runtimes that implement
  it. Check the values on the Crystal version and GC backend you deploy.
- **Workload matters:** measure the real concurrency, request body sizes and
  queue depths. Idle-process RSS is not peak RSS, and virtual memory reserved
  for fiber stacks is not the same as resident memory.

## GC environment variables

The libgc (Boehm) collector reads these variables at process start. They are
runtime tuning for measurement and diagnosis, not settings Catalyst emits:

| Variable | Effect | Caution |
|---|---|---|
| `GC_PRINT_STATS=1` | Log each collection to stderr | Diagnostic only; noisy under load |
| `GC_PRINT_VERBOSE_STATS=1` | More detailed collection log | Diagnostic only |
| `GC_LOG_FILE=path` | Write GC log to a file | Collector-specific |
| `GC_INITIAL_HEAP_SIZE=<bytes>` | Start with a larger heap (suffixes such as `k`, `M`, `G` accepted by libgc) | Can reduce early collections but raises baseline memory |
| `GC_MAXIMUM_HEAP_SIZE=<bytes>` | Cap collected heap size | Reaching the cap causes allocation failure/OOM; it does not make a service use less memory |
| `GC_DONT_GC=1` | Disable collections | Debugging only; never use in production |

These names and suffixes come from the collector's environment documentation
and can vary with the GC backend or Crystal build. Re-check them for your
Crystal version before relying on them.

## Fiber stacks

In Crystal 1.22 the fiber stack pool reserves 8 MiB stacks
(`Fiber::StackPool::STACK_SIZE = 8 * 1024 * 1024`) and reuses stacks of dead
fibers. A few thousand live fibers can therefore reserve a large amount of
virtual address space even when much of each stack is never touched. Stack
pool details are implementation-specific and may change between Crystal
versions: measure resident memory and live fiber count under real load rather
than assuming a fixed per-fiber cost. Rules CAT-051 and CAT-052 flag unbounded
fiber fan-out and blocking work inside spawned fibers.

## Typical sources of memory pressure

- **Whole-input reads:** `File.read`, `File.read_lines`, `IO#gets_to_end` and
  `IO#getb_to_end` materialize entire inputs. Streaming keeps a bounded buffer;
  see CAT-014 and `bench/cat-014/`.
- **Duplicate buffers:** `IO::Memory` used only to build a string, repeated
  `String#+`/`+=` in loops, and growing arrays/hashes without a capacity hint.
  See CAT-020, CAT-010 and CAT-038.
- **Bounded vs unbounded state:** caches, queues and channels that grow without
  a limit retain references for as long as they live; a static analyzer cannot
  tell an unbounded cache from one whose cardinality is bounded elsewhere.
- **Long-lived references:** closures or fibers capturing large objects,
  global/class-level collections, and per-request objects kept in fields.
- **Repeated per-iteration work:** constructing clients or opening resources in
  loops (CAT-054, CAT-028) and allocating whole collections when only one
  element is needed (CAT-008, CAT-032).

## How Catalyst rules map to this

| Rule | Typical memory cost | Notes |
|---|---|---|
| CAT-010 | Repeated string copies in loops | `String.build` reuses one buffer |
| CAT-014 | Whole file or stream read into one String | Opt-in; looped `gets_to_end`/`getb_to_end` is warning |
| CAT-020 | Intermediate `IO::Memory` buffer | `String.build` avoids the extra object |
| CAT-038 | Array/Hash growth reallocations | Opt-in; loop fill reveals a size hint |
| CAT-051 | Unbounded spawn fan-out and fiber stacks | Requires a prefilled sized semaphore to report |
| CAT-054 | New HTTP clients/connections per loop iteration | Reuse a client or pool |

For Catalyst's own measurement baseline, see `scripts/measure_self.sh` and the
[Development](README.md#development) section of the README.
