require "benchmark"

def serial(n)
  n.times { Process.run("true") }
end

def parallel(n, limit = 4)
  permits = Channel(Nil).new(limit)
  done = Channel(Nil).new(n)
  n.times do
    permits.send(nil)
    spawn do
      Process.run("true")
      permits.receive
      done.send(nil)
    end
  end
  n.times { done.receive }
end

puts "=== Serial external process vs bounded parallel workers ==="
puts ""

[10, 50, 100].each do |n|
  serial_time = Benchmark.measure { serial(n) }
  parallel_time = Benchmark.measure { parallel(n) }
  ratio = parallel_time.real > 0 ? (serial_time.real / parallel_time.real).round(2) : Float64::INFINITY
  puts "n=#{n.to_s.ljust(4)}  serial=#{serial_time.real.round(4).to_s.ljust(8)}s  parallel=#{parallel_time.real.round(4).to_s.ljust(8)}s  serial is #{ratio}x slower"
end
