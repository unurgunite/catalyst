require "benchmark"

puts "=== IO#gets_to_end vs streaming lines ==="
puts ""
puts "gets_to_end materializes all remaining input in a String; each_line keeps one line."
puts ""

[10, 100, 1_000, 10_000, 100_000].each do |n|
  content = "hello world\n" * n

  whole = Benchmark.measure {
    io = IO::Memory.new(content)
    io.gets_to_end
  }

  streamed = Benchmark.measure {
    io = IO::Memory.new(content)
    while line = io.gets
      line
    end
  }

  ratio = streamed.real > 0 ? (whole.real / streamed.real).round(2) : Float64::INFINITY
  puts "n=#{n.to_s.ljust(6)}  gets_to_end=#{whole.real.round(6).to_s.ljust(9)}s  each_line=#{streamed.real.round(6).to_s.ljust(9)}s  #{ratio}x faster"
end
