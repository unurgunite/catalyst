require "../../spec_helper"

module Catalyst
  module Rules
    describe ExceptionMessageMatch do
      rule = ExceptionMessageMatch.new

      describe "#check" do
        it "flags matching on ex.message directly" do
          assert_finding(rule, <<-CRYSTAL
            def timeout?(ex : Exception)
              ex.message.includes?("timed out") || false
            end
            CRYSTAL
          )
        end

        it "flags matching on an alias assigned from ex.message" do
          code = <<-CRYSTAL
            def timeout?(ex : Exception)
              msg = ex.message
              return false if msg.nil?
              msg.includes?("timed out") || msg.includes?("timeout")
            end
            CRYSTAL
          assert_finding(rule, code, 2)
        end

        it "flags regex and prefix matching on the message" do
          assert_finding(rule, <<-CRYSTAL
            def failed?(ex : Exception)
              ex.message =~ /timeout/ ? true : false
            end
            CRYSTAL
          )
        end

        it "ignores matching on an ordinary string" do
          assert_no_finding(rule, <<-CRYSTAL
            def header(value : String)
              label = value
              label.includes?("x")
            end
            CRYSTAL
          )
        end

        it "does not let an alias leak into another method" do
          assert_no_finding(rule, <<-CRYSTAL
            def remember(ex : Exception)
              msg = ex.message
              msg
            end
            def check(msg : String)
              msg.includes?("timeout")
            end
            CRYSTAL
          )
        end

        it "ignores a reassigned non-message value" do
          assert_no_finding(rule, <<-CRYSTAL
            def check(ex : Exception, value : String)
              msg = ex.message
              msg = value
              msg.includes?("timeout")
            end
            CRYSTAL
          )
        end
      end

      describe "#id" do
        it "returns CAT-058" do
          rule.id.should eq("CAT-058")
        end
      end

      describe "#severity" do
        it "returns warning" do
          rule.severity.should eq("warning")
        end
      end
    end
  end
end
