require "../../spec_helper"

module Catalyst
  module Rules
    describe SortFirstToMin do
      rule = SortFirstToMin.new

      describe "#check" do
        it "detects sort.first" do
          assert_finding(rule, "[1, 2, 3].sort.first")
        end

        it "detects sort.last" do
          assert_finding(rule, "[1, 2, 3].sort.last")
        end

        it "detects sort.first on method chain" do
          assert_finding(rule, "ary.map(&.id).sort.first")
        end

        it "ignores .first without sort" do
          assert_no_finding(rule, "[1, 2, 3].first")
        end

        it "ignores .last without sort" do
          assert_no_finding(rule, "[1, 2, 3].last")
        end

        it "ignores .min (already optimal)" do
          assert_no_finding(rule, "[1, 2, 3].min")
        end

        it "ignores .max (already optimal)" do
          assert_no_finding(rule, "[1, 2, 3].max")
        end

        it "ignores sort with block" do
          assert_no_finding(rule, "[1, 2, 3].sort { |a, b| b <=> a }.first")
        end

        it "ignores sort.first with argument" do
          assert_no_finding(rule, "%w(c b a).sort.first(2)")
        end

        it "ignores sort.last with argument" do
          assert_no_finding(rule, "%w(c b a).sort.last(2)")
        end
      end

      describe "#fix_replacement" do
        it "rewrites a normal sort.first" do
          fix_for(rule, "[1, 2, 3].sort.first\n").should eq("[1, 2, 3].min")
        end

        it "does not rewrite inside a longer receiver name" do
          code = "x = list.unsort.first + xs.sort.first\n"
          fix_for(rule, code).should eq("x = list.unsort.first + xs.min")
        end

        it "does not rewrite inside a regex literal" do
          code = "pattern = /sort.first/; [2, 1].sort.first\n"
          fix_for(rule, code).should eq("pattern = /sort.first/; [2, 1].min")
        end

        it "keeps a string literal untouched" do
          code = "puts \"sort.first\"; [2, 1].sort.first\n"
          fix_for(rule, code).should eq("puts \"sort.first\"; [2, 1].min")
        end

        it "declines a multi-line chain" do
          fix_for(rule, "xs.sort\n  .first\n").should be_nil
        end
      end

      describe "#id" do
        it "returns CAT-001" do
          rule.id.should eq("CAT-001")
        end
      end

      describe "#severity" do
        it "returns warning" do
          rule.severity.should eq("warning")
        end
      end

      describe "#description" do
        it "returns description text" do
          rule.description.should contain("min")
          rule.description.should contain("max")
        end
      end
    end
  end
end
