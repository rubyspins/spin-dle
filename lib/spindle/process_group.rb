# frozen_string_literal: true
# strict: true

module Spindle
  # Signals for a whole process group, named by the pid of its leader.
  module ProcessGroup
    def self.signal(id, name)
      Process.kill(name, -id)
    rescue Errno::ESRCH, Errno::EPERM
      nil
    end

    def self.running?(id)
      Process.kill(0, -id)
      !only_zombies?(id)
    rescue Errno::ESRCH
      false
    rescue Errno::EPERM
      true
    end

    # Linux still counts a dead process that its parent hasn't collected. When spindle isn't
    # process 1, and process 1 collects nothing, a dead grandchild stays like that for good.
    def self.only_zombies?(id)
      return false unless File.directory?("/proc/self")

      states = Dir.children("/proc").filter_map { |pid| state(pid, id) if pid.match?(/\A\d+\z/) }
      !states.empty? && states.all?("Z")
    end
    private_class_method :only_zombies?

    # The state letter of a member of the group, else nil. The line reads: pid (name) state parent group ...
    def self.state(pid, id)
      line = File.binread("/proc/#{pid}/stat")
      fields = line[(line.rindex(")") + 1)..].split
      fields[0] if fields[2].to_i == id
    rescue SystemCallError
      nil # it has just ended
    end
    private_class_method :state
  end
end
