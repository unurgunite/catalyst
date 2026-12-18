require "json"

module Catalyst
  module Formatters
    # # JSON array output. Each result is a JSON object in the array.
    class Json < Formatter
      # # Write findings as a JSON array to IO.
      def output(results : Array(Result), io : IO) : Nil
        io.puts results.to_json
      end
    end

    # # SARIF 2.1.0 output format.
    # # Complies with OASIS SARIF specification for integration
    # # with GitHub Code Scanning, VS Code, and other tools.
    class Sarif < Formatter
      # # Write findings as a SARIF document to IO.
      def output(results : Array(Result), io : IO) : Nil
        io.puts generate_sarif(results).to_json
      end

      private def generate_sarif(results : Array(Result))
        {
          "$schema" => "https://raw.githubusercontent.com/oasis-tcs/sarif-spec/master/Schemata/sarif-schema-2.1.0.json",
          "version" => "2.1.0",
          "runs"    => [sarif_run(results)],
        }
      end

      private def sarif_run(results : Array(Result))
        {
          "tool" => {
            "driver" => {
              "name"           => "catalyst",
              "version"        => VERSION,
              "informationUri" => "https://github.com/unurgunite/catalyst",
            },
          },
          "results" => results.map { |result| sarif_result(result) },
        }
      end

      private def sarif_result(result : Result)
        {
          "ruleId"    => result.rule_id,
          "level"     => result.severity == "error" ? "error" : "warning",
          "message"   => {"text" => result.message},
          "locations" => [{
            "physicalLocation" => {
              "artifactLocation" => {"uri" => result.file},
              "region"           => sarif_region(result),
            },
          }],
        }
      end

      private def sarif_region(result : Result)
        {"startLine" => result.line, "startColumn" => result.column}
      end
    end
  end
end
