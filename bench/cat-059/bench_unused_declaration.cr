require "benchmark"
require "../../src/catalyst"

puts "=== CAT-059 project index scan cost vs project size ==="
puts ""

path = File.tempname("catalyst_cat059", ".cr")
begin
  [100, 500, 1_000].each do |n|
    body = String.build do |io|
      n.times do |i|
        io.puts "CONST_#{i} = #{i}"
        io.puts "private def helper_#{i}; end"
      end
    end
    File.write(path, body)
    index_time = Benchmark.measure { Catalyst::ProjectIndex.build([path]) }
    puts "n=#{n.to_s.ljust(5)}  declarations=#{n * 2}  index=#{index_time.real.round(4)}s"
  end
ensure
  File.delete(path) if File.exists?(path)
end
