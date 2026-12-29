# frozen_string_literal: true

# The native command: spin build spindle
require_relative "../lib/spindle"

exit Spindle::CLI.new.run(ARGV)
