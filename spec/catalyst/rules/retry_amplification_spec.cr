require "../../spec_helper"

module Catalyst
  module Rules
    describe RetryAmplification do
      rule = RetryAmplification.new

      describe "#check" do
        it "flags a retrying call inside another retry loop" do
          code = <<-CR
            def get(url)
              5.times do
                begin
                  puts url
                rescue
                  sleep 1
                end
              end
            end

            def fetch(url)
              5.times do
                begin
                  get(url)
                rescue
                  sleep 1
                end
              end
            end
            CR
          assert_finding(rule, code)
        end

        it "ignores a retrying call outside a retry loop" do
          code = <<-CR
            def get(url)
              5.times do
                begin
                  puts url
                rescue
                  sleep 1
                end
              end
            end

            def fetch(url)
              get(url)
            end
            CR
          assert_no_finding(rule, code)
        end

        it "ignores a call to a method without a rescue backoff" do
          code = <<-CR
            def get(url)
              5.times { puts url }
            end

            def fetch(url)
              5.times do
                begin
                  get(url)
                rescue
                  sleep 1
                end
              end
            end
            CR
          assert_no_finding(rule, code)
        end

        it "ignores a loop with sleep but no rescue" do
          code = <<-CR
            def get(url)
              5.times { sleep 1 }
            end

            def fetch(url)
              5.times do
                begin
                  get(url)
                rescue
                  sleep 1
                end
              end
            end
            CR
          assert_no_finding(rule, code)
        end

        it "ignores a call with an explicit deadline" do
          code = <<-CR
            def get(url)
              5.times do
                begin
                  puts url
                rescue
                  sleep 1
                end
              end
            end

            def fetch(url)
              5.times do
                begin
                  get(url, deadline: 2.seconds)
                rescue
                  sleep 1
                end
              end
            end
            CR
          assert_no_finding(rule, code)
        end

        it "ignores a method calling itself inside its own retry loop" do
          code = <<-CR
            def get(url)
              5.times do
                begin
                  get(url)
                rescue
                  sleep 1
                end
              end
            end
            CR
          assert_no_finding(rule, code)
        end
      end

      describe "project mode" do
        it "resolves a retrying method declared in another file" do
          temp_dir do |dir|
            retry_file = write(dir, "retry.cr", <<-CR)
              def get(url)
                5.times do
                  begin
                    puts url
                  rescue
                    sleep 1
                  end
                end
              end
              CR
            app = write(dir, "app.cr", <<-CR)
              require "./retry"

              def fetch(url)
                5.times do
                  begin
                    get(url)
                  rescue
                    sleep 1
                  end
                end
              end
              CR

            default_runner = Catalyst::Runner.new(Catalyst::Config.default, Catalyst::Options.new, IO::Memory.new)
            default_runner.run([app]).should be_empty

            options = Catalyst::Options.new
            options.project = true
            project_runner = Catalyst::Runner.new(Catalyst::Config.default, options, IO::Memory.new)
            results = project_runner.run([app])
            results.map(&.rule_id).should contain("CAT-053")
            results.first.file.gsub("\\", "/").should eq(app.gsub("\\", "/"))
            results.first.line.should eq(6)
            retry_file.should_not be_empty
          end
        end
      end

      describe "#id" do
        it "returns CAT-053" do
          rule.id.should eq("CAT-053")
        end
      end

      describe "#severity" do
        it "returns warning" do
          rule.severity.should eq("warning")
        end
      end

      describe "#description" do
        it "mentions retry loops" do
          rule.description.should contain("retry")
        end
      end
    end
  end
end
