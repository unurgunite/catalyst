# CAT-055: fixed sleep in loop

An unconditional `sleep` on every loop iteration pauses once per item. If the
pause is intentional throttling, keep it explicit; if it is only meant to wait
between batches or after failures, move it out of the per-item path. Sleeps
inside a rescue clause are ignored as retry backoff.

## Before / After

```crystal
batches.each do |batch|
  send_batch(batch)
  sleep 500.milliseconds
end
```

```crystal
batches.each { |batch| send_batch(batch) }
sleep 500.milliseconds
```

## Results (macOS ARM, Crystal 1.22.3)

```
n=10     per_item=0.0125  s  once=0.0119  s  per_item is 1.04x slower
n=100    per_item=0.1266  s  once=0.1026  s  per_item is 1.23x slower
n=1000   per_item=1.255   s  once=1.0033  s  per_item is 1.25x slower
```

> [!NOTE]
> With a fixed 1 ms pause the total sleep time dominates for both shapes; the
> cost of per-item sleeping shows when the pause is absent or conditional and
> when items could run concurrently.

## Run

`crystal run bench/cat-055/bench_fixed_sleep_in_loop.cr`
