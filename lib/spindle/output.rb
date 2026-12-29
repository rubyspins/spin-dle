# frozen_string_literal: true
# strict: true

module Spindle
  # Labelled lines waiting for stdout. It holds a limited amount, and writing never blocks.
  class Output
    SYSTEM = "spindle" # the label of spindle's own lines
    LIMIT = 1_048_576
    # What a pipe that select calls writable takes without blocking (PIPE_BUF on macOS).
    # O_NONBLOCK would do too, but every program sharing the terminal would get it.
    WRITE = 512
    BURST = 256 # writes per pass, so signals are still seen
    COLORS = [36, 33, 32, 35, 34, 96, 93, 92, 95, 94].freeze

    attr_reader :closed

    def initialize(names, color)
      @width = [SYSTEM.length, names.map(&:length).max].max
      @prefixes = {}
      @prefixes[SYSTEM] = prefix(SYSTEM, color ? 90 : nil)
      names.each_with_index do |name, i|
        @prefixes[name] = prefix(name, color ? COLORS[i % COLORS.length] : nil)
      end
      @queue = []
      @bytes = 0
      @offset = 0
      @closed = false
    end

    # Lines are bytes: a program may print anything.
    def line(name, text)
      return if @closed

      entry = @prefixes[name] + text.b + "\n".b
      @queue << entry
      @bytes += entry.bytesize
    end

    def log(text) = line(SYSTEM, text)

    def empty? = @queue.empty?

    # Stop reading from the processes while this holds.
    def full? = @bytes >= LIMIT

    def flush
      BURST.times do
        return if @queue.empty? || !$stdout.wait_writable(0)

        write(@queue[0])
      end
    rescue Errno::EPIPE, Errno::EIO, IOError
      @closed = true
      @queue.clear
      @bytes = 0
    end

    private

    def prefix(name, color)
      label = "#{name.ljust(@width)} | "
      (color ? "\e[#{color}m#{label}\e[0m" : label).b
    end

    def write(entry)
      written = $stdout.syswrite(entry.byteslice(@offset, WRITE))
      @offset += written
      @bytes -= written
      return if @offset < entry.bytesize

      @queue.shift
      @offset = 0
    end
  end
end
