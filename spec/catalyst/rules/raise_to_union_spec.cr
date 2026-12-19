require "../../spec_helper"

module Catalyst
  module Rules
    describe ExceptionToUnion do
      rule = ExceptionToUnion.new

      describe "#check" do
        it "detects raise with exception class" do
          assert_finding(rule, <<-CRYSTAL
            def process(id : Int32) : String
              raise ArgumentError.new("invalid id")
            end
            CRYSTAL
          )
        end

        it "detects raise with string" do
          assert_finding(rule, <<-CRYSTAL
            def lookup(key : String) : String?
              raise "not found"
            end
            CRYSTAL
          )
        end

        it "does not flag raise without args" do
          assert_no_finding(rule, <<-CRYSTAL
            def cleanup
              raise
            end
            CRYSTAL
          )
        end

        it "does not flag raise in top-level code" do
          assert_no_finding(rule, <<-CRYSTAL
            raise "fatal error"
            CRYSTAL
          )
        end

        it "does not flag raise in bang method (validate! raises by contract)" do
          assert_no_finding(rule, <<-CRYSTAL
            def validate!
              raise ArgumentError.new("invalid config")
            end
            CRYSTAL
          )
        end

        it "does not flag raise in initialize (breaks constructor contract)" do
          assert_no_finding(rule, <<-CRYSTAL
            def initialize(name : String)
              raise ArgumentError.new("blank") if name.empty?
            end
            CRYSTAL
          )
        end

        it "still flags raise in predicate method" do
          assert_finding(rule, <<-CRYSTAL
            def valid?
              raise "unreachable"
              true
            end
            CRYSTAL
          )
        end

        it "resets bang state between defs" do
          assert_finding(rule, <<-CRYSTAL
            def validate!
              raise "bad"
            end
            def process(id : Int32) : String
              raise ArgumentError.new("invalid id")
            end
            CRYSTAL
          )
        end

        it "skips a typed error class rescued in the same file" do
          assert_no_finding(rule, <<-CRYSTAL
            class LimitError < Exception; end
            def fetch
              raise LimitError.new("slow down")
            end
            def run
              fetch
            rescue LimitError
              nil
            end
            CRYSTAL
          )
        end

        it "still flags a typed error class that is never rescued" do
          assert_finding(rule, <<-CRYSTAL
            class LimitError < Exception; end
            def fetch
              raise LimitError.new("slow down")
            end
            CRYSTAL
          )
        end

        it "flags generic Exception and RuntimeError even when rescued" do
          assert_finding(rule, <<-CRYSTAL
            def fetch
              raise RuntimeError.new("boom")
            end
            CRYSTAL
          )
          assert_finding(rule, <<-CRYSTAL
            def fetch
              raise Exception.new("boom")
            end
            CRYSTAL
          )
        end

        it "does not flag a raised error held in a variable" do
          assert_no_finding(rule, <<-CRYSTAL
            def reraise(error : Exception)
              raise error
            end
            CRYSTAL
          )
        end

        it "respects configured ignore_classes" do
          configured = ExceptionToUnion.new
          configured.configure({"ignore_classes" => YAML::Any.new([YAML::Any.new("LimitError")])})
          assert_no_finding(configured, <<-CRYSTAL
            class LimitError < Exception; end
            def fetch
              raise LimitError.new("slow down")
            end
            CRYSTAL
          )
        end

        it "skips an error class rescued in another project file" do
          temp_dir do |dir|
            write(dir, "errors.cr", "class LimitError < Exception; end\n")
            worker = write(dir, "worker.cr", <<-CRYSTAL)
              require "./errors"
              def fetch
                raise LimitError.new("slow down")
              end
              CRYSTAL
            handler = write(dir, "handler.cr", <<-CRYSTAL)
              require "./errors"
              def run
                fetch
              rescue LimitError
                nil
              end
              CRYSTAL
            config = full_config("  CAT-045:\n    enabled: true\n")
            options = Catalyst::Options.new
            options.project = true
            runner = Catalyst::Runner.new(config, options, IO::Memory.new)
            runner.run([worker, handler]).map(&.rule_id).should_not contain("CAT-045")
          end
        end
      end

      describe "#id" do
        it "returns CAT-045" do
          rule.id.should eq("CAT-045")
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
