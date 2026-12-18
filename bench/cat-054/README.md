# CAT-054: `HTTP::Client.new` inside a loop

Constructing `HTTP::Client.new` inside `while`, `loop`, `each`, or `times`
creates a new client (and, once used, a new connection) on every iteration.
Reuse one client across iterations or use a client pool instead.

The rule reports only when the client is closed or uses the block form;
a blockless client that the enclosing method never closes is already CAT-028's
finding, so the same line is not reported twice. A factory that returns a
client is left alone when it is not constructing the client inside a loop.

## Before / After

```crystal
3.times do
  client = HTTP::Client.new("https://example.com")
  client.get("/")
  client.close
end
```

```crystal
client = HTTP::Client.new("https://example.com")
3.times { client.get("/") }
client.close
```

## Results (macOS ARM, Crystal 1.22.3)

```
=== HTTP::Client.new per iteration vs reuse one client ===

n=10      per_iteration=2.3e-5   s  reused=1.0e-6   s  27.86x faster
n=100     per_iteration=4.4e-5   s  reused=1.0e-6   s  55.35x faster
n=1000    per_iteration=0.000658 s  reused=2.0e-6   s  404.77x faster
n=10000   per_iteration=0.005508 s  reused=1.0e-5   s  569.83x faster
n=100000  per_iteration=0.052811 s  reused=9.0e-5   s  586.79x faster
```

> [!NOTE]
> This benchmark measures client construction and teardown; a real request
> also pays for a new connection handshake on every iteration. The main
> benefit is connection reuse and bounded resource use, not only CPU time.

## Run

`crystal run bench/cat-054/bench_http_client_new_in_loop.cr`
