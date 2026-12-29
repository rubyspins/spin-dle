# frozen_string_literal: true
# strict: true

require_relative "spindle/version"
require_relative "spindle/procfile"
require_relative "spindle/env_file"
require_relative "spindle/output"
require_relative "spindle/child"
require_relative "spindle/process_group"
require_relative "spindle/signals"
require_relative "spindle/supervisor"
require_relative "spindle/cli"

# Runs every process in a Procfile: labels their output and stops them together.
module Spindle
  @init_count = (@init_count || 0) + 1

  def self.init_count = @init_count
end
