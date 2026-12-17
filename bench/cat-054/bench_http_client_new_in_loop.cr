require "benchmark"
require "http"

puts "=== HTTP::Client.new per iteration vs reuse one client ==="
puts ""
puts "Reusing a client avoids constructing a client and connection per iteration."
puts ""

[10, 100, 1_000, 10_000, 100_000].each do |n|
  per_iteration = Benchmark.measure {
    n.times do
      client = HTTP::Client.new(URI.new("http", "localhost", 9999))
      client.close
    end
  }

  reused = Benchmark.measure {
    client = HTTP::Client.new(URI.new("http", "localhost", 9999))
    n.times { client.object_id }
    client.close
  }

  ratio = reused.real > 0 ? (per_iteration.real / reused.real).round(2) : Float64::INFINITY
  puts "n=#{n.to_s.ljust(6)}  per_iteration=#{per_iteration.real.round(6).to_s.ljust(9)}s  reused=#{reused.real.round(6).to_s.ljust(9)}s  #{ratio}x faster"
end
