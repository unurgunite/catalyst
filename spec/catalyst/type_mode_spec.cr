require "../spec_helper"

describe Catalyst::TypeMode do
  it "asks the compiler for variable types at a position" do
    temp_dir do |dir|
      path = write(dir, "fixture.cr", <<-CR)
        def build_list
          [1, 2, 3]
        end

        list = build_list
        items = [1, 2]
        items.each do |i|
          list.includes?(i)
        end
        CR
      mode = Catalyst::TypeMode.new
      mode.type_of(path, 8, 3, "list").should eq("Array(Int32)")
    end
  end

  it "returns nil when the source cannot be analyzed" do
    temp_dir do |dir|
      path = write(dir, "broken.cr", "def (\n")
      Catalyst::TypeMode.new.type_of(path, 1, 1, "x").should be_nil
    end
  end

  it "flags a typed Array receiver only when type mode is enabled, not a Set" do
    temp_dir do |dir|
      path = write(dir, "fixture.cr", <<-CR)
        def build_list
          [1, 2, 3]
        end

        def build_set
          Set{1, 2, 3}
        end

        list = build_list
        set = build_set
        items = [1, 2]
        items.each do |i|
          list.includes?(i)
          set.includes?(i)
        end
        CR

      default_runner = Catalyst::Runner.new(Catalyst::Config.default, Catalyst::Options.new, IO::Memory.new)
      default_runner.run([path]).select(&.rule_id.== "CAT-004").should be_empty

      options = Catalyst::Options.new
      options.type_mode = true
      typed_runner = Catalyst::Runner.new(Catalyst::Config.default, options, IO::Memory.new)
      findings = typed_runner.run([path]).select(&.rule_id.== "CAT-004")
      findings.size.should eq(1)
      findings.first.line.should eq(13)
    end
  end
end
