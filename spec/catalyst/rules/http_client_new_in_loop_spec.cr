require "../../spec_helper"

module Catalyst
  module Rules
    describe HttpClientNewInLoop do
      rule = HttpClientNewInLoop.new

      describe "#check" do
        it "detects a closed client constructed per times iteration" do
          code = <<-CRYSTAL
            3.times do
              client = HTTP::Client.new("https://example.com")
              client.get("/")
              client.close
            end
            CRYSTAL
          assert_finding(rule, code)
        end

        it "detects block-form clients constructed inside each" do
          code = <<-CRYSTAL
            urls.each do |url|
              HTTP::Client.new(url) { |client| client.get("/") }
            end
            CRYSTAL
          assert_finding(rule, code)
        end

        it "detects a block-form client constructed inside while" do
          code = <<-CRYSTAL
            while running
              HTTP::Client.new(uri) { |client| client.get("/") }
            end
            CRYSTAL
          assert_finding(rule, code)
        end

        it "ignores a client created once before a loop" do
          code = <<-CRYSTAL
            client = HTTP::Client.new("https://example.com")
            3.times { client.get("/") }
            client.close
            CRYSTAL
          assert_no_finding(rule, code)
        end

        it "ignores a factory returning a client outside a loop" do
          code = <<-CRYSTAL
            def build_client(url) : HTTP::Client
              HTTP::Client.new(url)
            end
            CRYSTAL
          assert_no_finding(rule, code)
        end

        it "ignores a loop that calls a client factory" do
          code = <<-CRYSTAL
            def build_client(url) : HTTP::Client
              HTTP::Client.new(url)
            end

            urls.each { |url| build_client(url) }
            CRYSTAL
          assert_no_finding(rule, code)
        end

        it "ignores other resource constructors in loops" do
          code = <<-CRYSTAL
            3.times do
              socket = TCPSocket.new("example.com", 80)
              socket.close
            end
            CRYSTAL
          assert_no_finding(rule, code)
        end

        it "does not duplicate CAT-028 on an unclosed loop client" do
          code = <<-CRYSTAL
            3.times do
              client = HTTP::Client.new("https://example.com")
              client.get("/")
            end
            CRYSTAL
          assert_no_finding(rule, code)
          assert_finding(HttpClientLeak.new, code)
        end
      end

      describe "#id" do
        it "returns CAT-054" do
          rule.id.should eq("CAT-054")
        end
      end

      describe "#severity" do
        it "returns warning" do
          rule.severity.should eq("warning")
        end
      end

      describe "#description" do
        it "returns description text" do
          rule.description.should contain("HTTP::Client")
          rule.description.should contain("loop")
        end
      end
    end
  end
end
