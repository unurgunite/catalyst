require "benchmark"

class TimeoutError < Exception
end

ex = TimeoutError.new("request timed out while reading headers")
msg = ex.message || ""

puts "=== Exception message matching vs typed rescue ==="
puts ""

[10, 100, 1_000, 10_000, 100_000].each do |n|
  message = Benchmark.measure {
    n.times do
      msg.includes?("timed out") || msg.includes?("timeout")
    end
  }
  typed = Benchmark.measure {
    n.times { ex.is_a?(TimeoutError) }
  }
  ratio = typed.real > 0 ? (message.real / typed.real).round(2) : Float64::INFINITY
  puts "n=#{n.to_s.ljust(6)}  message=#{message.real.round(4).to_s.ljust(8)}s  typed=#{typed.real.round(4).to_s.ljust(8)}s  message is #{ratio}x slower"
end
