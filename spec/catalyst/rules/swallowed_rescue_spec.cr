require "../../spec_helper"

module Catalyst
  module Rules
    describe SwallowedRescue do
      rule = SwallowedRescue.new

      describe "#check" do
        it "flags a silent rescue that sends nil" do
          assert_finding(rule, <<-CRYSTAL
            spawn do
              fetch
            rescue
              ch.send(nil)
            end
            CRYSTAL
          )
        end

        it "flags an empty rescue" do
          assert_finding(rule, <<-CRYSTAL
            begin
              fetch
            rescue
            end
            CRYSTAL
          )
        end

        it "flags a silent rescue of Exception" do
          assert_finding(rule, <<-CRYSTAL
            begin
              fetch
            rescue Exception
              nil
            end
            CRYSTAL
          )
        end

        it "does not flag a rescue that logs" do
          assert_no_finding(rule, <<-CRYSTAL
            begin
              fetch
            rescue ex
              Log.warn { ex.message }
            end
            CRYSTAL
          )
        end

        it "does not flag a rescue that re-raises" do
          assert_no_finding(rule, <<-CRYSTAL
            begin
              fetch
            rescue ex
              raise ex
            end
            CRYSTAL
          )
        end

        it "does not flag a typed rescue" do
          assert_no_finding(rule, <<-CRYSTAL
            begin
              fetch
            rescue IO::TimeoutError
              nil
            end
            CRYSTAL
          )
        end
      end

      describe "#id" do
        it "returns CAT-057" do
          rule.id.should eq("CAT-057")
        end
      end

      describe "#enabled_by_default?" do
        it "is opt-in" do
          rule.enabled_by_default?.should be_false
        end
      end
    end
  end
end
