#!/usr/bin/env ruby

# Edge cases of a real run, on this machine:
#   spin build spindle && ruby integration/edges.rb build/bin/spindle
#   ruby integration/edges.rb ruby -Ilib exe/spindle
require "pty"
require "tempfile"
require "tmpdir"

COMMAND = ARGV.empty? ? [File.expand_path("../build/bin/spindle", __dir__)] : ARGV.dup
Result = Struct.new(:code, :seconds, :log, :left)

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# TAG in a Procfile marks processes, so leftovers can be found (and only ours killed).
def run(procfile, *args, timeout: "1", signals: [], limit: 6, out: nil, ready: nil)
  tag = "edge#{Process.pid}x#{rand(10**9)}"
  Dir.mktmpdir do |dir|
    log = "#{dir}/log"
    File.write(log, "")
    File.binwrite("#{dir}/Procfile", procfile.gsub("TAG", tag))
    pid = Process.spawn(*COMMAND, "-f", "#{dir}/Procfile", "--timeout", timeout, *args,
      out: out || log, err: out ? log : %i[child out])
    if ready
      sleep 0.05 until File.binread(log).include?(ready)
    elsif signals.any?
      sleep 0.05 until system("pgrep", "-f", tag, out: File::NULL)
      sleep 0.2
    end
    t = now
    signals.each_with_index do |sig, i|
      sleep 0.2 if i > 0
      Process.kill(sig, pid)
    end
    status = nil
    until status || now - t > limit
      sleep 0.02
      _, status = Process.wait2(pid, Process::WNOHANG)
    end
    seconds = now - t
    unless status
      Process.kill(:KILL, pid)
      Process.wait(pid)
    end
    left = `pgrep -f #{tag}`.split
    system("pkill", "-KILL", "-f", tag) if left.any?
    code = status ? status.exitstatus || "sig#{status.termsig}" : "HUNG"
    Result.new(code, seconds, File.binread(log), left)
  end
end

def lines(result, name) = result.log.lines.filter_map { |l| l.split("| ".b, 2)[1] if l.start_with?(name.b) }

STUBBORN = "trap '' INT TERM; echo ready; while :; do sleep 0.1; : TAG; done"
CASES = {
  "noisy child still sees TERM" => lambda {
    File.open(File::NULL, "w") do |null|
      r = run("a: exec yes TAG\n", signals: [:TERM], out: null)
      [r, r.code == 0 && r.seconds < 2]
    end
  },
  "stalled reader still sees TERM" => lambda {
    _, writer = IO.pipe
    r = run("a: exec yes TAG\n", signals: [:TERM], out: writer)
    [r, r.code != "HUNG" && r.seconds < 3]
  },
  "closed output stops everything" => lambda {
    reader, writer = IO.pipe
    Thread.new do
      sleep 0.5
      reader.close
    end
    r = run("a: while :; do echo TAG; sleep 0.1; done\n", out: writer)
    [r, r.code == 141]
  },
  "silent grandchild ignoring TERM is killed" => lambda {
    r = run("a: (#{STUBBORN}) >/dev/null 2>&1 & sleep 0.3; exit 3\n")
    [r, r.code == 3 && r.seconds > 1]
  },
  "escaped process holding the pipe does not hang us" => lambda {
    r = run("a: ruby -e 'fork { Process.setsid; sleep 10 }'; echo last; exit 3\n", limit: 9)
    [r, r.code == 3 && lines(r, "a") == ["last\n"]]
  },
  "bytes pass through unchanged" => lambda {
    r = run("a\u00e9: printf 'h\\303\\251\\nw\\303\\266\\n\\377\\376\\nlast'\n")
    [r, r.code == 0 && lines(r, "a\u00e9") == ["h\xC3\xA9\n".b, "w\xC3\xB6\n".b, "\xFF\xFE\n".b, "last\n".b]]
  },
  "SIGQUIT stops everything" => lambda {
    r = run("a: while :; do sleep 0.1; : TAG; done\n", signals: [:QUIT])
    [r, r.code == 0]
  },
  "SIGHUP stops everything" => lambda {
    r = run("a: while :; do sleep 0.1; : TAG; done\n", signals: [:HUP])
    [r, r.code == 0]
  },
  "timeout kills" => lambda {
    r = run("a: #{STUBBORN}\n", signals: [:TERM], ready: "a       | ready")
    [r, r.code == 137 && r.seconds.between?(1, 2.5)]
  },
  "second SIGINT kills at once" => lambda {
    r = run("a: #{STUBBORN}\n", timeout: "10", signals: %i[INT INT], ready: "a       | ready")
    [r, r.code == 130 && r.seconds < 2]
  },
  "one SIGINT after TERM does not kill" => lambda {
    r = run("a: trap '' INT; trap 'sleep 0.6; echo drained; exit 0' TERM; echo ready; while :; do sleep 0.1; done\n",
      timeout: "5", signals: %i[TERM INT], ready: "a       | ready")
    [r, r.code == 0 && r.log.include?("drained")]
  },
  "missing command" => lambda {
    r = run("a: no-such-command-TAG\nb: while :; do sleep 0.1; : TAG; done\n")
    [r, r.code == 127]
  },
  "bad timeout refused" => lambda {
    r = run("a: true\n", timeout: "abc")
    [r, r.code == 2]
  },
  "NaN timeout refused" => lambda {
    r = run("a: true\n", timeout: "nan")
    [r, r.code == 2]
  },
  "empty command refused" => lambda {
    r = run("a:\n")
    [r, r.code == 2]
  },
  "duplicate name refused" => lambda {
    r = run("a: true\na: true\n")
    [r, r.code == 2]
  },
  "comments and blank lines" => lambda {
    r = run("# note\n\na: echo hi\n")
    [r, r.code == 0 && lines(r, "a") == ["hi\n"]]
  },
  "Ctrl-C reaches the processes as TERM" => lambda {
    r = run("a: trap 'echo term; exit 0' TERM; echo ready; while :; do sleep 0.1; done\n", signals: [:INT], ready: "a       | ready")
    [r, r.code == 0 && lines(r, "a").include?("term\n")]
  },
  "only the named processes" => lambda {
    r = run("a: echo one\nb: echo two\nc: echo three\n", "b")
    [r, r.code == 0 && lines(r, "b") == ["two\n"] && !r.log.match?(/one|three/)]
  },
  "unknown name refused" => lambda {
    r = run("a: true\n", "nope")
    [r, r.code == 2 && r.log.include?("no nope")]
  },
  "check runs nothing" => lambda {
    r = run("a: echo ran\n", "check")
    [r, r.code == 0 && !r.log.include?("ran") && r.log.end_with?(": a\n")]
  },
  "env file reaches the processes" => lambda {
    Tempfile.create("env") do |file|
      file.write("GREETING='hi there'\n")
      file.close
      r = run("a: echo $GREETING\n", "--env", file.path)
      [r, r.code == 0 && lines(r, "a") == ["hi there\n"]]
    end
  },
  "a bad env file does not show its content" => lambda {
    Tempfile.create("env") do |file|
      file.write("A=1\ns3cret value\n")
      file.close
      r = run("a: true\n", "--env", file.path)
      [r, r.code == 2 && r.log.include?("line 2") && !r.log.include?("s3cret")]
    end
  },
  "color only on a terminal" => lambda {
    colors = [nil, "1"].map do |no_color|
      PTY.spawn({ "NO_COLOR" => no_color }, *COMMAND, "-f", File.join(__dir__, "Procfile.hello")) do |out, _, pid|
        text = +""
        begin
          loop { text << out.readpartial(1024) }
        rescue EOFError, Errno::EIO
          Process.wait(pid)
        end
        break text
      end
    end
    r = run("a: echo hi\n")
    [r, colors[0].include?("\e[36mhello   | \e[0mhi") && !colors[1].include?("\e[") && !r.log.include?("\e[")]
  },
  "20 MB without a newline" => lambda {
    r = run("a: head -c 20000000 /dev/zero | tr '\\0' x; echo; echo END\n", timeout: "5", limit: 30)
    [r, r.code == 0 && r.log.count("x") >= 20_000_000 && lines(r, "a").last == "END\n"]
  }
}.freeze

results = CASES.map { |name, body| [name, Thread.new { body.call }] }.map { |name, thread| [name, *thread.value] }
failed = results.count do |name, r, ok|
  ok &&= r.left.empty?
  puts "[#{ok ? "PASS" : "FAIL"}] #{name}: exit=#{r.code} #{format("%.2f", r.seconds)}s left=#{r.left.size}"
  puts r.log[-600..] || r.log unless ok || r.log.bytesize > 100_000
  !ok
end
puts failed.zero? ? "ALL #{results.size} EDGE CASES PASSED" : "#{failed} FAILED"
exit(failed.zero? ? 0 : 1)
