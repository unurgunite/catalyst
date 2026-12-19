require "benchmark"

def drain_silent(n)
  errors = 0
  n.times do
    begin
      raise "failed"
    rescue
      errors += 1
      nil
    end
  end
  errors
end

def drain_accounted(n)
  errors = 0
  n.times do
    begin
      raise "failed"
    rescue ex
      errors += ex.message.nil? ? 1 : 1
    end
  end
  errors
end

puts "=== Silent rescue vs accounted failure ==="
puts ""

[10, 100, 1_000, 10_000].each do |n|
  silent = Benchmark.measure { drain_silent(n) }
  accounted = Benchmark.measure { drain_accounted(n) }
  ratio = accounted.real > 0 ? (accounted.real / silent.real).round(2) : Float64::INFINITY
  puts "n=#{n.to_s.ljust(5)}  silent=#{silent.real.round(4).to_s.ljust(8)}s  accounted=#{accounted.real.round(4).to_s.ljust(8)}s  accounted is #{ratio}x"
end
