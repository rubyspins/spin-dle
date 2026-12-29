# frozen_string_literal: true
# strict: true

module Spindle
  # One started process: the leader of its own process group, and the pipe it writes to.
  class Child
    MAX_LINE = 65_536 # a longer line is printed in pieces

    attr_reader :name, :pid, :io
    attr_accessor :exited

    def self.start(entry, env)
      reader, writer = IO.pipe
      begin
        pid = Process.spawn(env, "/bin/sh", "-c", entry.command,
          pgroup: true, in: "/dev/null", out: writer, err: writer, close_others: true)
      rescue SystemCallError
        reader.close
        raise
      ensure
        writer.close
      end
      new(entry.name, pid, reader)
    end

    def initialize(name, pid, io)
      @name = name
      @pid = pid
      @io = io
      @partial = "".b
      @exited = false
    end

    # One read per pass: reading until the pipe is empty would never end for a noisy process.
    def read(output)
      chunk = @io.read_nonblock(16_384)
      start = 0
      while (newline = chunk.index("\n", start))
        @partial << chunk.byteslice(start, newline - start)
        flush(output)
        start = newline + 1
      end
      @partial << chunk.byteslice(start, chunk.bytesize - start) if start < chunk.bytesize
      flush(output) if @partial.bytesize > MAX_LINE
      nil
    rescue IO::WaitReadable
      nil
    rescue IOError, Errno::EIO # EOFError is an IOError
      close(output)
    end

    private

    def close(output)
      flush(output) unless @partial.empty?
      @io.close
      nil
    end

    def flush(output)
      output.line(@name, @partial)
      @partial = "".b
    end
  end
end
