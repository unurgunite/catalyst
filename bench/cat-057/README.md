# CAT-057: swallowed rescue

The performance problem is not the rescue itself: it is that a swallowed
error hides missing work while callers continue and cache partial results.
The benchmark shows how little the silent branch does with the failure
compared with accounting for it, which is why the missing work goes
unnoticed.

## Before / After

```crystal
spawn do
  fetch
rescue
  ch.send(nil)
end
```

```crystal
spawn do
  begin
    ch.send(fetch)
  rescue ex
    Log.warn { "fetch failed: #{ex.message}" }
    ch.send(nil)
  end
end
```

## Results (macOS ARM, Crystal 1.22.3)

```
n=100    silent=0.0006  s  accounted=0.0007  s  accounted is 1.04x
n=1000   silent=0.0064  s  accounted=0.0063  s  accounted is 0.98x
n=10000  silent=0.0646  s  accounted=0.0654  s  accounted is 1.01x
```

## Run

`crystal run bench/cat-057/bench_swallowed_rescue.cr`
