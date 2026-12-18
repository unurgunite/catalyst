require "benchmark"

puts "=== Fixed sleep per iteration vs one pause after the loop ==="
puts ""
puts "A per-iteration sleep pays the scheduler pause N times instead of once."
puts ""

[10, 100, 1_000].each do |n|
  per_item = Benchmark.measure {
    n.times { sleep 1.millisecond }
  }
  once = Benchmark.measure {
    sleep(n.milliseconds)
  }
  ratio = once.real > 0 ? (per_item.real / once.real).round(2) : Float64::INFINITY
  puts "n=#{n.to_s.ljust(5)}  per_item=#{per_item.real.round(4).to_s.ljust(8)}s  once=#{once.real.round(4).to_s.ljust(8)}s  per_item is #{ratio}x slower"
end
