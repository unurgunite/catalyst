# CAT-059: unused declarations in a project index

CAT-059 is opt-in and needs `--project`, so it pays for building the syntax
index and for one extra project-wide reference scan. The index is syntax-only
and scales linearly with the number of files and declarations; the benchmark
measures building an index for a single generated file with increasing
declaration counts.

## Before / After

```crystal
# app.cr
private def helper
end
```

```text
$ catalyst --project --rules CAT-059 --severity hint app.cr
app.cr:1:12 — CAT-059: Unused private method `helper` ...
```

## Results (macOS ARM, Crystal 1.22.3)

```
n=100    declarations=200   index=0.0009s
n=500    declarations=1000  index=0.0044s
n=1000   declarations=2000  index=0.0087s
```

## Run

`crystal run bench/cat-059/bench_unused_declaration.cr`
