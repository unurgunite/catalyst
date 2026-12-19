require "../../spec_helper"

module Catalyst
  module Rules
    describe SerialProcessInMap do
      rule = SerialProcessInMap.new

      describe "#check" do
        it "flags a helper that runs a process inside map" do
          assert_finding(rule, <<-CRYSTAL
            def convert(path)
              Process.run("convert", [path])
            end

            def plan(paths)
              paths.map { |p| convert(p) }
            end
            CRYSTAL
          )
        end

        it "flags Process.run directly inside each" do
          assert_finding(rule, <<-CRYSTAL
            paths.each do |path|
              Process.run("convert", [path])
            end
            CRYSTAL
          )
        end

        it "flags a bare system call inside map" do
          assert_finding(rule, <<-'CRYSTAL')
            paths.map { |path| system("convert #{path}") }
            CRYSTAL
        end

        it "does not flag a process inside a spawn block" do
          assert_no_finding(rule, <<-CRYSTAL
            paths.each do |path|
              spawn do
                Process.run("convert", [path])
              end
            end
            CRYSTAL
          )
        end

        it "does not flag process creation outside a loop" do
          assert_no_finding(rule, <<-CRYSTAL
            Process.run("convert", ["one.png"])
            CRYSTAL
          )
        end

        it "does not flag a non-process helper inside map" do
          assert_no_finding(rule, <<-CRYSTAL
            def convert(path)
              path.upcase
            end

            def plan(paths)
              paths.map { |p| convert(p) }
            end
            CRYSTAL
          )
        end
      end

      describe "#id" do
        it "returns CAT-056" do
          rule.id.should eq("CAT-056")
        end
      end

      describe "#severity" do
        it "returns info" do
          rule.severity.should eq("info")
        end
      end
    end
  end
end
