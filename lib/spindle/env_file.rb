# frozen_string_literal: true
# strict: true

module Spindle
  # The `KEY=value` lines of an env file. Errors name the line, never what is on it.
  module EnvFile
    def self.parse(text)
      vars = {}
      number = 0
      text.each_line do |raw|
        number += 1
        line = raw.strip
        next if line.empty? || line.start_with?("#")

        line = line[7..].strip if line.start_with?("export ")
        equals = line.index("=")
        key = equals ? line[0, equals] : ""
        raise Error, "env file line #{number}: expected KEY=value" unless key.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)

        vars[key] = value(line[(equals + 1)..])
      end
      vars
    end

    # 'as is', "with \n and \" escapes", or bare.
    def self.value(text)
      return text if text.length < 2
      return text[1..-2] if text.start_with?("'") && text.end_with?("'")
      return text unless text.start_with?('"') && text.end_with?('"')

      text[1..-2].gsub(/\\./) { |pair| pair == "\\n" ? "\n" : pair[1..] }
    end
    private_class_method :value
  end
end
