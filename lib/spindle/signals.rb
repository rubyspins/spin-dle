# frozen_string_literal: true
# strict: true

module Spindle
  # Turns signals into bytes on a pipe, so that IO.select wakes up for them.
  class Signals
    NAMES = %w[TERM INT HUP QUIT CHLD].freeze

    attr_reader :io, :interrupts

    def initialize
      @io, @wakeup = IO.pipe
      @interrupts = 0
    end

    # The pipe is all the handlers touch. When it is full, a wakeup is due anyway.
    def trap_all
      NAMES.each do |name|
        Signal.trap(name) do
          @wakeup.write_nonblock(name[0])
        rescue IO::WaitWritable, IOError
          nil
        end
      end
    end

    # The first letters of the signals that came in. Counts the Ctrl-Cs.
    def read
      letters = @io.read_nonblock(1024)
      @interrupts += letters.count("I")
      letters
    rescue IO::WaitReadable
      ""
    end
  end
end
