require "../../spec_helper"

module Catalyst
  module Rules
    describe RegexNewInMethod do
      rule = RegexNewInMethod.new

      describe "#check" do
        it "detects Regex.new" do
          assert_finding(rule, "Regex.new(/pattern/)")
        end

        it "detects Regex.compile" do
          assert_finding(rule, "Regex.compile(\"pattern\")")
        end

        it "detects Regex.new in method" do
          assert_finding(rule, "def foo\n  Regex.new(/x/)\nend")
        end

        # There is no value to hoist when the pattern is computed, so the
        # suggestion would be inapplicable. This is the shape of a helper
        # method that takes the pattern as a parameter.
        it "ignores a dynamic pattern" do
          assert_no_finding(rule, "def foo(p)\n  Regex.new(p)\nend")
        end

        it "ignores Regex.new assigned to constant" do
          assert_no_finding(rule, "RE = Regex.new(/pattern/)")
        end

        it "ignores non-Regex calls" do
          assert_no_finding(rule, "Foo.new(\"bar\")")
        end
      end

      describe "#fix_replacement" do
        it "hoists a standalone call in a constant scope" do
          fix_all_for(rule, "class Foo\n  Regex.new(\"ab\")\nend").should eq(
            "class Foo\n  AB = Regex.new(\"ab\")\nend"
          )
        end

        it "declines a call assigned to a local" do
          fix_for(rule, %q(x = Regex.new("ab"))).should be_nil
        end

        it "declines a call inside a method" do
          code = <<-CR
            def foo
              Regex.new("ab")
            end
            CR
          fix_for(rule, code).should be_nil
        end
      end

      describe "#id" do
        it "returns CAT-039" do
          rule.id.should eq("CAT-039")
        end
      end

      describe "#severity" do
        it "returns info" do
          rule.severity.should eq("info")
        end
      end

      describe "#description" do
        it "returns description text" do
          rule.description.should contain("Regex.new")
        end
      end
    end
  end
end
