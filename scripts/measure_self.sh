#!/usr/bin/env bash
# Measure Catalyst's own wall time, peak RSS and GC activity on a fixed target.
# Usage: scripts/measure_self.sh [--runs N] [--no-build] <path> [path...]
set -euo pipefail

runs=3
build=1
targets=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --runs)
      [ "$#" -ge 2 ] || { echo "measure_self: --runs needs a value" >&2; exit 2; }
      runs="$2"
      shift 2
      ;;
    --no-build)
      build=0
      shift
      ;;
    -h|--help)
      echo "Usage: scripts/measure_self.sh [--runs N] [--no-build] <path> [path...]"
      echo "Measures wall time, peak RSS and GC stats for bin/catalyst on the given paths."
      exit 0
      ;;
    --)
      shift
      while [ "$#" -gt 0 ]; do targets+=("$1"); shift; done
      ;;
    -*)
      echo "measure_self: unknown option $1" >&2
      exit 2
      ;;
    *)
      targets+=("$1")
      shift
      ;;
  esac
done

if [ "${#targets[@]}" -eq 0 ]; then
  echo "measure_self: give at least one path (relative to repo root, or absolute)" >&2
  echo "  example: scripts/measure_self.sh src" >&2
  exit 2
fi
if ! [[ "$runs" =~ ^[1-9][0-9]*$ ]]; then
  echo "measure_self: --runs must be a positive integer" >&2
  exit 2
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [ "$build" -eq 1 ]; then
  crystal build src/catalyst.cr --release -o bin/catalyst
fi
if [ ! -x bin/catalyst ]; then
  echo "measure_self: bin/catalyst missing; run without --no-build first" >&2
  exit 2
fi
if [ ! -x /usr/bin/time ]; then
  echo "measure_self: /usr/bin/time is required" >&2
  exit 2
fi

os="$(uname -s)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/catalyst-measure.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

wall_file="$tmp/wall.txt"
rss_file="$tmp/rss.txt"
: > "$wall_file"
: > "$rss_file"

parse_wall() {
  if [ "$os" = "Darwin" ]; then
    awk '/ real / { print $1; exit }' "$1"
  else
    awk -F': ' '/Elapsed \\(wall clock\\) time/ { print $2; exit }' "$1" |
      awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; print s }'
  fi
}

parse_rss_kb() {
  if [ "$os" = "Darwin" ]; then
    awk '/maximum resident set size/ { printf "%.1f\n", $1 / 1024; exit }' "$1"
  else
    awk -F': ' '/Maximum resident set size/ { print $2; exit }' "$1"
  fi
}

i=1
while [ "$i" -le "$runs" ]; do
  if [ "$os" = "Darwin" ]; then
    /usr/bin/time -l bin/catalyst --format json --severity hint "${targets[@]}" \
      > "$tmp/out.json" 2> "$tmp/time.txt"
  else
    /usr/bin/time -v bin/catalyst --format json --severity hint "${targets[@]}" \
      > "$tmp/out.json" 2> "$tmp/time.txt"
  fi
  wall="$(parse_wall "$tmp/time.txt")"
  rss="$(parse_rss_kb "$tmp/time.txt")"
  printf '%s\n' "$wall" >> "$wall_file"
  printf '%s\n' "$rss" >> "$rss_file"
  printf 'run %d: wall=%ss rss=%s KiB\n' "$i" "$wall" "$rss"
  i=$((i + 1))
done

median_of() {
  sort -n "$1" | awk '
    { a[NR] = $1 }
    END {
      if (NR % 2 == 1) printf "%.3f", a[(NR + 1) / 2]
      else printf "%.3f", (a[NR / 2] + a[NR / 2 + 1]) / 2
    }'
}

echo "median: wall=$(median_of "$wall_file")s rss=$(median_of "$rss_file") KiB"
echo "targets: ${targets[*]}"

# GC_PRINT_STATS is noisy by design; capture it separately so it does not
# distort the timed runs above.
if GC_PRINT_STATS=1 bin/catalyst --format json --severity hint "${targets[@]}" \
  > "$tmp/gc_out.json" 2> "$tmp/gc.txt"; then
  collections="$(grep -c '^GC #[0-9]' "$tmp/gc.txt" || true)"
  last_gc="$(grep '^GC #' "$tmp/gc.txt" | tail -1 || true)"
  echo "gc: collections=$collections"
  [ -n "$last_gc" ] && echo "gc last: $last_gc"
fi
