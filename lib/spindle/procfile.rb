# frozen_string_literal: true
# strict: true

module Spindle
  # A mistake in the arguments, the Procfile or the env file.
  class Error < StandardError; end

  # The `name: command` lines of a Procfile.
  module Procfile
    Entry = Struct.new(:name, :command)

    def self.parse(text)
      entries = []
      number = 0
      text.each_line do |raw|
        number += 1
        line = raw.strip
        next if line.empty? || line.start_with?("#")

        entries << entry(line, number, entries)
      end
      raise Error, "no processes in the Procfile" if entries.empty?

      entries
    end

    def self.entry(line, number, entries)
      colon = line.index(":")
      raise Error, "Procfile line #{number}: expected `name: command`" if colon.nil? || colon.zero?

      name = line[0, colon].strip
      command = line[(colon + 1)..].strip
      raise Error, "Procfile line #{number}: no command for #{name}" if command.empty?
      raise Error, "Procfile line #{number}: #{name} is already defined" if entries.any? { |other| other.name == name }

      Entry.new(name, command)
    end
    private_class_method :entry
  end
end
