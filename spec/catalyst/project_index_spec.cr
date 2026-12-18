require "../spec_helper"

describe Catalyst::ProjectIndex do
  it "indexes requires, types, methods, constants and references across files" do
    temp_dir do |dir|
      logger = write(dir, "logger.cr", <<-CR)
        module App
          module Log
            DEFAULT_LEVEL = "info"

            def self.info(message : String, &)
              puts message
            end
          end
        end
        CR
      app = write(dir, "app.cr", <<-'CR')
        require "./logger"

        name = "x"
        App::Log.info("hello #{name}")
        CR

      index = Catalyst::ProjectIndex.build([logger, app])
      index.skipped.should be_empty
      index.ast_for(logger).should_not be_nil
      index.requires[app].should eq(["./logger"])
      index.require_edges[app].should eq([logger])
      index.declared_type?("App::Log").should be_true
      index.types["App::Log"].should eq(Set{logger})
      index.constants["DEFAULT_LEVEL"].should eq(Set{logger})
      index.takes_block?("info", "App::Log").should be_true
      index.methods.any? { |method_def| method_def.name == "info" && method_def.owner == "App::Log" && method_def.takes_block }.should be_true
      index.references["App::Log"].should eq(Set{app})
    end
  end

  it "skips unreadable or unparsable files without raising" do
    temp_dir do |dir|
      good = write(dir, "good.cr", "class Ok\nend\n")
      bad = write(dir, "bad.cr", "class (\n")
      index = Catalyst::ProjectIndex.build([good, bad, File.join(dir, "missing.cr")])
      index.declared_type?("Ok").should be_true
      index.skipped.should contain(bad)
      index.skipped.should contain(File.join(dir, "missing.cr"))
    end
  end

  it "resolves a cross-file logger block overload only in project mode" do
    temp_dir do |dir|
      write(dir, "logger.cr", <<-CR)
        module App
          module Log
            def self.info(message : String, &)
              yield
            end
          end
        end
        CR
      app = write(dir, "app.cr", <<-'CR')
        require "./logger"

        name = "x"
        App::Log.info("hello #{name}")
        CR

      default_runner = Catalyst::Runner.new(Catalyst::Config.default, Catalyst::Options.new, IO::Memory.new)
      default_runner.run([app]).should be_empty

      options = Catalyst::Options.new
      options.project = true
      project_runner = Catalyst::Runner.new(Catalyst::Config.default, options, IO::Memory.new)
      results = project_runner.run([app])
      results.map(&.rule_id).should contain("CAT-037")
    end
  end
end
