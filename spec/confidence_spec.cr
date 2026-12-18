require "./spec_helper"

describe "confidence values" do
  allowed = %w[low medium high]

  it "uses only low, medium or high for every rule" do
    Catalyst::Rule.all.each do |rule|
      allowed.includes?(rule.confidence).should be_true,
        "#{rule.id} declares confidence #{rule.confidence.inspect}"
    end
  end

  it "keeps every opt-in rule at medium or low" do
    Catalyst::Rule.all.each do |rule|
      next if rule.enabled_by_default?

      rule.confidence.should_not eq("high"),
        "#{rule.id} is opt-in for uncertainty but declares high confidence"
    end
  end

  it "does not call logging advice high when it depends on local declarations" do
    # The positive case needs a block overload; this file resolves the stdlib
    # logger only when it requires "log".
    code = %(require "log"\nLog.info("x=\#{x}"))
    run_rule(Catalyst::Rules::LoggingBlock.new, code).first.confidence.should eq("medium")
  end
end
