require "benchmark"

puts "=== Nested retries vs one retry layer ==="
puts ""
puts "A nested retrying call runs its inner attempts on every outer attempt."
puts ""

def inner_attempts : Int32
  attempts = 0
  5.times do
    begin
      attempts += 1
      raise "fail"
    rescue
    end
  end
  attempts
end

def nested_attempts : Int32
  attempts = 0
  5.times do
    begin
      attempts += 1
      attempts += inner_attempts
    rescue
    end
  end
  attempts
end

def single_attempts : Int32
  attempts = 0
  5.times do
    begin
      attempts += 1
      raise "fail"
    rescue
    end
  end
  attempts
end

[10, 100, 1_000, 10_000, 100_000].each do |n|
  nested = Benchmark.measure {
    n.times { nested_attempts }
  }
  single = Benchmark.measure {
    n.times { single_attempts }
  }
  ratio = single.real > 0 ? (nested.real / single.real).round(2) : Float64::INFINITY
  puts "n=#{n.to_s.ljust(6)}  nested=#{nested.real.round(6).to_s.ljust(9)}s  single=#{single.real.round(6).to_s.ljust(9)}s  nested is #{ratio}x slower"
end
