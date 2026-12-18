require "../../spec_helper"

module Catalyst
  module Rules
    describe FixedSleepInLoop do
      rule = FixedSleepInLoop.new

      describe "#check" do
        it "flags a fixed sleep on every iteration" do
          code = <<-CR
            batches.each do |batch|
              send_batch(batch)
              sleep 500.milliseconds
            end
            CR
          assert_finding(rule, code)
        end

        it "flags a constant sleep inside times" do
          code = <<-CR
            3.times do
              work
              sleep 1
            end
            CR
          assert_finding(rule, code)
        end

        it "ignores sleep inside a rescue backoff" do
          code = <<-CR
            5.times do
              begin
                fetch
              rescue ex
                sleep 1.second
              end
            end
            CR
          assert_no_finding(rule, code)
        end

        it "ignores sleep outside a loop" do
          code = <<-CR
            send_batch(batch)
            sleep 500.milliseconds
            CR
          assert_no_finding(rule, code)
        end

        it "ignores sleep in a rescue outside a loop" do
          code = <<-CR
            begin
              fetch
            rescue
              sleep 1
            end
            CR
          assert_no_finding(rule, code)
        end

        it "ignores a non-fixed sleep argument" do
          code = <<-CR
            batches.each do |batch|
              send_batch(batch)
              sleep batch.pause
            end
            CR
          assert_no_finding(rule, code)
        end

        it "ignores sleep inside a block method that is not a loop" do
          code = <<-CR
            batches.map do |batch|
              sleep 1
              batch
            end
            CR
          assert_no_finding(rule, code)
        end

        it "is opt-in and low confidence" do
          rule.enabled_by_default?.should be_false
          results = run_rule(rule, "3.times do\n  sleep 1\nend\n")
          results.size.should eq(1)
          results.first.confidence.should eq("low")
        end
      end

      describe "#id" do
        it "returns CAT-055" do
          rule.id.should eq("CAT-055")
        end
      end

      describe "#severity" do
        it "returns info" do
          rule.severity.should eq("info")
        end
      end

      describe "#description" do
        it "mentions sleep" do
          rule.description.should contain("sleep")
        end
      end
    end
  end
end
