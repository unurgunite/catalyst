# CAT-056: serial external process in map/each

Starting one external process per element from `map`/`each` waits for each
process before starting the next one. A bounded worker pool overlaps the
process waits while capping concurrency.

## Before / After

```crystal
paths.map { |path| Process.run("convert", [path]) }
```

```crystal
permits = Channel(Nil).new(4)
done = Channel(Nil).new(paths.size)
paths.each do |path|
  permits.send(nil)
  spawn do
    Process.run("convert", [path])
    permits.receive
    done.send(nil)
  end
end
paths.size.times { done.receive }
```

## Results (macOS ARM, Crystal 1.22.3)

```
n=10    serial=0.0158  s  parallel=0.0056  s  serial is 2.83x slower
n=50    serial=0.0726  s  parallel=0.0238  s  serial is 3.05x slower
n=100   serial=0.1462  s  parallel=0.0459  s  serial is 3.18x slower
```

## Run

`crystal run bench/cat-056/bench_serial_process_in_map.cr`

The benchmark starts a trivial `true` process so it measures process startup
and waiting overhead; real commands pay more per invocation.
