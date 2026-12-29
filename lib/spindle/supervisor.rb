# frozen_string_literal: true
# strict: true

module Spindle
  # Starts the processes, waits for the first to end or for a signal, and stops the rest.
  #
  # Only IO.select may block here. A noisy process, a stalled reader or a process that left
  # its group must never keep a signal or the timeout from being handled.
  class Supervisor
    KILL_GRACE = 1.0 # seconds for killed processes to go and for unread output

    def initialize(output, timeout)
      @output = output
      @timeout = timeout
      @signals = Signals.new
      @children = []
      @groups = [] # process groups that may still have members
      @stop_at = nil
      @give_up_at = nil
      @status = nil
    end

    # Runs until everything has stopped, and returns the exit status.
    def run(entries, env)
      @signals.trap_all
      start_all(entries, env)
      loop do
        reap
        kill("timeout reached", 137) if @stop_at && now >= @stop_at
        break if finished?

        wait_for_events
        stop("output closed", 141) if @output.closed
      end
      status = @status || 0
      @output.log("exiting with #{status}")
      @output.flush
      status
    end

    private

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def start_all(entries, env)
      entries.each do |entry|
        child = Child.start(entry, env)
        @children << child
        @groups << child.pid
        @output.log("started #{entry.name} (pid #{child.pid})")
      rescue SystemCallError => e
        stop("cannot start #{entry.name} (#{e.message})", 127)
        break
      end
    end

    # Always TERM, also for Ctrl-C: job workers finish the job they are on for TERM, not for INT.
    # The first reason to stop decides the exit status.
    def stop(reason, status)
      return if @stop_at

      @stop_at = now + @timeout
      @status = status
      @output.log("#{reason}, stopping everything (up to #{@timeout} s)")
      @groups.each { |group| ProcessGroup.signal(group, "TERM") }
    end

    def kill(reason, status)
      return if @give_up_at

      @give_up_at = now + KILL_GRACE
      return if @groups.empty?

      @status = status if @status.nil?
      @output.log("#{reason}, killing what is left")
      @groups.each { |group| ProcessGroup.signal(group, "KILL") }
      nil
    end

    def handle_signals
      @signals.read.each_char do |signal|
        case signal
        when "I" then interrupt
        when "T" then stop("received SIGTERM", nil)
        when "H" then stop("received SIGHUP", nil)
        when "Q" then stop("received SIGQUIT", nil)
        end
      end
    end

    def interrupt
      stop("received SIGINT", nil)
      kill("received SIGINT again", 130) if @signals.interrupts > 1
    end

    # As process 1 this also collects orphans, which are nobody else's to wait for.
    def reap
      while (reaped = Process.wait2(-1, Process::WNOHANG))
        pid, status = reaped
        child = @children.find { |other| other.pid == pid }
        ended(child, status) if child
      end
      forget_empty_groups
    rescue Errno::ECHILD
      forget_empty_groups
    end

    # strict: allow Spinel has no type for a Process::Status
    def ended(child, status)
      child.exited = true
      code = status.signaled? ? 128 + status.termsig : status.exitstatus
      if @stop_at
        @output.log("#{child.name} ended with #{code}")
      else
        stop("#{child.name} ended with #{code}", code)
      end
    end

    # A group can outlive its leader. Once it is empty its id may be reused, so never signal it again.
    def forget_empty_groups
      @children.each do |child|
        @groups.delete(child.pid) if child.exited && @groups.include?(child.pid) && !ProcessGroup.running?(child.pid)
      end
    end

    # With every group gone, a pipe that is still open belongs to a process that left its
    # group: take what is there, but don't wait for that process.
    def finished?
      return true if @give_up_at && now >= @give_up_at
      return false unless @groups.empty? && @output.empty?

      pipes = open_pipes
      pipes.empty? || IO.select(pipes, nil, nil, 0).nil? # strict: allow select answers nil or lists of anything
    end

    # strict: allow a list of pipes has no typed form
    def open_pipes = @children.map(&:io).reject(&:closed?)

    def wait_for_events
      reads = [@signals.io]
      reads += open_pipes unless @output.full?
      writes = @output.empty? ? [] : [$stdout]
      # Processes that aren't our children send no CHLD when they end, so poll while stopping.
      ready = IO.select(reads, writes, nil, @stop_at ? 0.05 : 1.0)
      return unless ready

      # strict: allow select answers nil or lists of anything
      handle_signals if ready[0].include?(@signals.io)
      @children.each { |child| child.read(@output) if ready[0].include?(child.io) } # strict: allow as above
      @output.flush
    end
  end
end
