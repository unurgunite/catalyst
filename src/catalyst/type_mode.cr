require "json"

# Experimental compiler-backed type provider (spike).
#
# Crystal's `Crystal::Compiler` is not a stable public library API: requiring
# `compiler/crystal/compiler` from an external program pulls compiler build
# details (in this environment it fails on missing `LibLLVM::IS_LT_170`),
# and its types are tied to the compiler version. The only interface that
# works without embedding the compiler is its CLI tool:
#
#   crystal tool context FILE -c FILE:LINE:COL -f json
#
# which returns the local variable types visible at a source position. It is
# opt-in and invoked only when the caller explicitly enables type mode.
module Catalyst
  class TypeMode
    @cache = {} of {String, Int32, Int32} => Hash(String, String)?

    def initialize(@crystal : String = ENV["CRYSTAL"]? || "crystal")
    end

    # # Types of the local variables visible at a 1-based source position.
    # # Returns nil when the compiler is unavailable, the file does not
    # # compile, or the tool output is unusable.
    def types_at(file : String, line : Int32, column : Int32) : Hash(String, String)?
      key = {file, line, column}
      return @cache[key] if @cache.has_key?(key)

      result = query(file, line, column)
      @cache[key] = result
      result
    end

    # # Type of one variable at a 1-based source position, or nil.
    def type_of(file : String, line : Int32, column : Int32, name : String) : String?
      types_at(file, line, column).try(&.[name]?)
    end

    private def query(file : String, line : Int32, column : Int32) : Hash(String, String)?
      output = IO::Memory.new
      errors = IO::Memory.new
      cursor = "#{file}:#{line}:#{column}"
      status = Process.run(
        @crystal,
        ["tool", "context", file, "-c", cursor, "-f", "json"],
        output: output,
        error: errors,
      )
      return nil unless status.success?

      parse_contexts(output.to_s)
    rescue File::Error | IO::Error
      nil
    end

    private def parse_contexts(raw : String) : Hash(String, String)?
      payload = JSON.parse(raw)
      contexts = payload["contexts"]?.try(&.as_a?)
      return nil if contexts.nil? || contexts.empty?
      entries = contexts.first.as_h?
      return nil unless entries

      types = {} of String => String
      entries.each do |name, value|
        if type = value.as_s?
          types[name] = type unless type.empty?
        end
      end
      types
    rescue JSON::ParseException
      nil
    end
  end
end
