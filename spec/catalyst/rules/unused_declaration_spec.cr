require "../../spec_helper"

private def run_cat059(dir, code, config = full_config("  CAT-059:\n    enabled: true\n"))
  file = write(dir, "app.cr", code)
  options = Catalyst::Options.new
  options.project = true
  runner = Catalyst::Runner.new(config, options, IO::Memory.new)
  runner.run([file]).select(&.rule_id.==("CAT-059"))
end

module Catalyst
  module Rules
    describe UnusedDeclaration do
      rule = UnusedDeclaration.new

      describe "#check" do
        it "flags an unused private method, constant and getter" do
          temp_dir do |dir|
            results = run_cat059(dir, <<-CRYSTAL)
              class Config
                DEFAULT_LIMIT = 10
                getter file_fetch : String

                private def helper
                end
              end
              CRYSTAL
            results.size.should eq(3)
            messages = results.map(&.message).join("\n")
            messages.should contain("private method `helper`")
            messages.should contain("constant `DEFAULT_LIMIT`")
            messages.should contain("getter `file_fetch`")
          end
        end

        it "does not flag declarations used in the project" do
          temp_dir do |dir|
            results = run_cat059(dir, <<-CRYSTAL)
              class Config
                DEFAULT_LIMIT = 10
                getter file_fetch : String

                private def helper
                end

                def run
                  helper
                  @file_fetch
                  DEFAULT_LIMIT
                end
              end
              CRYSTAL
            results.should be_empty
          end
        end

        it "does not flag public methods" do
          temp_dir do |dir|
            results = run_cat059(dir, <<-CRYSTAL)
              class Config
                def public_api
                end
              end
              CRYSTAL
            results.should be_empty
          end
        end

        it "does not flag a declaration used from another required file" do
          temp_dir do |dir|
            write(dir, "config.cr", <<-CRYSTAL)
              class Config
                private def helper
                end
              end
              CRYSTAL
            app = write(dir, "app.cr", <<-CRYSTAL)
              require "./config"
              Config.new.helper
              CRYSTAL
            options = Catalyst::Options.new
            options.project = true
            runner = Catalyst::Runner.new(full_config("  CAT-059:\n    enabled: true\n"), options, IO::Memory.new)
            runner.run([app]).select(&.rule_id.==("CAT-059")).should be_empty
          end
        end

        it "respects configured ignore_names" do
          temp_dir do |dir|
            config = full_config("  CAT-059:\n    enabled: true\n    params:\n      ignore_names:\n        - helper\n")
            results = run_cat059(dir, <<-CRYSTAL, config)
              class Config
                private def helper
                end
              end
              CRYSTAL
            results.should be_empty
          end
        end

        it "stays silent without --project" do
          temp_dir do |dir|
            file = write(dir, "app.cr", "class Config\n  private def helper\n  end\nend\n")
            runner = Catalyst::Runner.new(full_config("  CAT-059:\n    enabled: true\n"), Catalyst::Options.new, IO::Memory.new)
            runner.run([file]).select(&.rule_id.==("CAT-059")).should be_empty
          end
        end

        it "flags a top-level unused constant" do
          temp_dir do |dir|
            results = run_cat059(dir, "DEFAULT_PORT = 8080\n")
            results.size.should eq(1)
            results.first.message.should contain("constant `DEFAULT_PORT`")
          end
        end
      end

      describe "#id" do
        it "returns CAT-059" do
          rule.id.should eq("CAT-059")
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
