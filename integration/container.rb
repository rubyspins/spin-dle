#!/usr/bin/env ruby

# spindle as process 1 in a container, without --init:
#   bin/build-linux arm64 && ruby integration/container.rb arm64
#   TEST_MODE=cruby ruby integration/container.rb arm64      (IMAGE=ruby:4.0-slim, ENGINE=docker)

require "open3"
require "tmpdir"

ARCH = ARGV[0] || "arm64"
ROOT = File.expand_path("..", __dir__)
MODE = ENV.fetch("TEST_MODE", "native")
ENGINE = ENV.fetch("ENGINE", "docker")
BIN = File.join(ROOT, "build", "linux-#{ARCH}", "spindle")
IMAGE = ENV.fetch("IMAGE", MODE == "cruby" ? "ruby:4.0-slim" : "alpine:3.21")

abort "missing binary: #{BIN}" if MODE == "native" && !File.executable?(BIN)

def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def run_cmd(*cmd)
  out, err, status = Open3.capture3(*cmd)
  [out, err, status.exitstatus]
end

def wait_for_log(cid, pattern, timeout: 10.0)
  deadline = monotonic + timeout
  loop do
    out, err, = run_cmd(ENGINE, "logs", cid)
    combined = out + err
    return combined if combined.match?(pattern)
    return nil if monotonic >= deadline

    sleep 0.05
  end
end

def container_exit_code(cid)
  out, = run_cmd(ENGINE, "inspect", "-f", "{{.State.ExitCode}}", cid)
  out.strip.to_i
end

def with_container(procfile_content, timeout_arg: "2")
  Dir.mktmpdir("spindle-pid1-") do |dir|
    pf = File.join(dir, "Procfile")
    File.write(pf, procfile_content)
    # No --init: spindle itself is process 1.
    args = [ENGINE, "run", "-d"]
    args += ["--platform", "linux/#{ARCH}"] if MODE == "native"
    # Podman's default, journald, drops lines after check 7's flood.
    args += ["--log-driver", "k8s-file"] if ENGINE == "podman"
    args += ["-v", "#{pf}:/Procfile:ro"]
    args += if MODE == "cruby"
              ["-v", "#{ROOT}:/gem:ro", IMAGE, "ruby", "-I/gem/lib", "/gem/exe/spindle", "-f", "/Procfile", "--timeout", timeout_arg]
            else
              ["-v", "#{BIN}:/spindle:ro", IMAGE, "/spindle", "-f", "/Procfile", "--timeout", timeout_arg]
            end
    out, err, code = run_cmd(*args)
    abort "#{ENGINE} run failed (#{code}): #{err}" unless code == 0
    cid = out.strip
    begin
      yield cid
    ensure
      run_cmd(ENGINE, "rm", "-f", cid)
    end
  end
end

failures = []
def check(label, passed, detail, failures)
  status = passed ? "PASS" : "FAIL"
  puts "[#{status}] (#{MODE}/#{ARCH}) #{label}: #{detail}"
  failures << "#{label}: #{detail}" unless passed
end

# 1. PID 1 identity + graceful stop via docker stop (SIGTERM)
with_container(<<~PROCFILE) do |cid|
  web: trap 'echo web-graceful-start; sleep 0.4; echo web-graceful-done; exit 0' TERM; echo web-ready; while true; do sleep 0.2; done
  jobs: trap 'echo jobs-graceful-start; sleep 0.4; echo jobs-graceful-done; exit 0' TERM; echo jobs-ready; while true; do sleep 0.2; done
PROCFILE
  logs = wait_for_log(cid, /web-ready.*jobs-ready|jobs-ready.*web-ready/m)
  check("1. graceful stop (startup)", !logs.nil? && run_cmd(ENGINE, "exec", cid, "cat", "/proc/1/cmdline")[0].include?("spindle"),
    logs ? "ready" : "timed out waiting for ready", failures)

  t0 = monotonic
  run_cmd(ENGINE, "stop", "-t", "10", cid)
  elapsed = monotonic - t0
  out, err, = run_cmd(ENGINE, "logs", cid)
  all_logs = out + err
  code = container_exit_code(cid)
  ok = code == 0 &&
       elapsed < 2.5 &&
       all_logs.include?("web-graceful-done") &&
       all_logs.include?("jobs-graceful-done")
  check("1. graceful stop (SIGTERM)", ok,
    format("exit=%d elapsed=%.2fs web_done=%s jobs_done=%s",
      code, elapsed, all_logs.include?("web-graceful-done"), all_logs.include?("jobs-graceful-done")),
    failures)
end

# 2. Orphaned grandchild zombie reaping while PID 1 keeps running
with_container(<<~PROCFILE) do |cid|
  worker: trap 'exit 0' TERM; echo worker-ready; while true; do sleep 0.2; done
  spawner: i=0; while [ $i -lt 5 ]; do ( (sleep 0.1; exit 0) & exit 0 ); i=$((i+1)); done; echo spawner-done; trap 'exit 0' TERM; while true; do sleep 0.2; done
PROCFILE
  logs = wait_for_log(cid, /spawner-done/)
  sleep 0.5
  # Scan /proc inside the live container for any zombie ('Z') processes
  zout, = run_cmd(
    ENGINE, "exec", cid, "sh", "-c",
    'z=0; for p in /proc/[0-9]*/stat; do st=$(awk "{print \$3}" "$p" 2>/dev/null); [ "$st" = "Z" ] && z=$((z+1)); done; ' \
    'echo "zombies=$z pid1=$(cat /proc/1/comm)"'
  )
  zline = zout.strip
  run_cmd(ENGINE, "stop", "-t", "5", cid)
  code = container_exit_code(cid)
  expected_comm = MODE == "cruby" ? "pid1=ruby" : "pid1=spindle"
  ok = !logs.nil? && zline.include?("zombies=0") && zline.include?(expected_comm) && code == 0
  check("2. orphan zombie reaping", ok,
    "live_check=(#{zline}) spawned=#{!logs.nil?} stop_exit=#{code}", failures)
end

# 3. Stubborn child ignoring SIGTERM -> SIGKILL after timeout
with_container(<<~PROCFILE, timeout_arg: "1.5") do |cid|
  polite: trap 'echo polite-done; exit 0' TERM; echo polite-ready; while true; do sleep 0.2; done
  stubborn: trap '' TERM; echo stubborn-ready; while true; do sleep 1; done
PROCFILE
  wait_for_log(cid, /stubborn-ready.*polite-ready|polite-ready.*stubborn-ready/m)
  t0 = monotonic
  run_cmd(ENGINE, "stop", "-t", "10", cid)
  elapsed = monotonic - t0
  out, err, = run_cmd(ENGINE, "logs", cid)
  all_logs = out + err
  code = container_exit_code(cid)
  ok = elapsed >= 1.3 && elapsed < 3.5 &&
       all_logs.include?("polite-done") &&
       all_logs.include?("killing what is left") &&
       code != 0
  check("3. stubborn child SIGKILL timeout", ok,
    format("exit=%d elapsed=%.2fs polite_done=%s sigkill_sent=%s",
      code, elapsed, all_logs.include?("polite-done"), all_logs.include?("killing what is left")),
    failures)
end

# 4. Child exits non-zero (42) -> stops sibling cleanly and container exits 42
with_container(<<~PROCFILE) do |cid|
  web: trap 'echo web-stopped; exit 0' TERM; echo web-ready; while true; do sleep 0.2; done
  crasher: echo crasher-ready; sleep 0.3; exit 42
PROCFILE
  t0 = monotonic
  run_cmd(ENGINE, "wait", cid)
  elapsed = monotonic - t0
  out, err, = run_cmd(ENGINE, "logs", cid)
  all_logs = out + err
  code = container_exit_code(cid)
  ok = code == 42 && elapsed < 3.0 && all_logs.include?("web-stopped")
  check("4. child crash exit status", ok,
    format("exit=%d elapsed=%.2fs web_stopped=%s", code, elapsed, all_logs.include?("web-stopped")),
    failures)
end

# 5. Child spawns grandchild in same pgroup holding stdout pipe, then exits 7
with_container(<<~PROCFILE) do |cid|
  web: trap 'echo web-stopped; exit 0' TERM; echo web-ready; while true; do sleep 0.2; done
  leaker: echo leaker-ready; (trap 'echo grandchild-term; exit 0' TERM; while true; do sleep 0.2; done) & sleep 0.2; exit 7
PROCFILE
  t0 = monotonic
  run_cmd(ENGINE, "wait", cid)
  elapsed = monotonic - t0
  out, err, = run_cmd(ENGINE, "logs", cid)
  all_logs = out + err
  code = container_exit_code(cid)
  ok = code == 7 && elapsed < 3.0 && all_logs.include?("web-stopped") && all_logs.include?("grandchild-term")
  check("5. lingering pgroup grandchild cleanup", ok,
    format("exit=%d elapsed=%.2fs web_stopped=%s grandchild_term=%s",
      code, elapsed, all_logs.include?("web-stopped"), all_logs.include?("grandchild-term")),
    failures)
end

# 6. Two SIGINTs, first forwarded, second kills without waiting for the timeout
with_container(<<~PROCFILE, timeout_arg: "10") do |cid|
  stubborn: trap '' INT TERM; echo stubborn-ready; while true; do sleep 0.2; done
PROCFILE
  wait_for_log(cid, /\| stubborn-ready/)
  t0 = monotonic
  2.times do
    run_cmd(ENGINE, "kill", "-s", "INT", cid)
    sleep 0.2
  end
  run_cmd(ENGINE, "wait", cid)
  elapsed = monotonic - t0
  code = container_exit_code(cid)
  check("6. second SIGINT kills", code == 130 && elapsed < 4, format("exit=%d elapsed=%.2fs", code, elapsed), failures)
end

# 7. A child that never stops writing must not keep PID 1 from seeing SIGTERM
with_container("noisy: exec yes noise\n") do |cid|
  sleep 0.5
  t0 = monotonic
  run_cmd(ENGINE, "stop", "-t", "8", cid)
  elapsed = monotonic - t0
  code = container_exit_code(cid)
  check("7. noisy child", code == 0 && elapsed < 4, format("exit=%d elapsed=%.2fs", code, elapsed), failures)
end

# 8. A silent grandchild still gets its time to finish after its leader is gone
with_container(<<~PROCFILE) do |cid|
  web: (trap 'sleep 0.5; echo grandchild-drained >/proc/1/fd/1; exit 0' TERM; touch /tmp/ready; while true; do sleep 0.1; done) >/dev/null 2>&1 & until [ -f /tmp/ready ]; do sleep 0.1; done; exit 3
PROCFILE
  run_cmd(ENGINE, "wait", cid)
  out, err, = run_cmd(ENGINE, "logs", cid)
  drained = (out + err).include?("grandchild-drained")
  code = container_exit_code(cid)
  check("8. silent grandchild drains", code == 3 && drained, "exit=#{code} drained=#{drained}", failures)
end

# 9. A process that left its group and holds the pipe must not keep the container up
with_container("web: setsid sleep 60 & sleep 0.3; exit 3\n") do |cid|
  t0 = monotonic
  running = -> { run_cmd(ENGINE, "inspect", "-f", "{{.State.Running}}", cid)[0].strip == "true" }
  sleep 0.1 while running.call && monotonic - t0 < 10
  elapsed = monotonic - t0
  stopped = !running.call
  code = container_exit_code(cid)
  check("9. escaped process", stopped && code == 3, format("stopped=%s exit=%d elapsed=%.2fs", stopped, code, elapsed), failures)
end

# 10. Not process 1, and process 1 collects nothing: a dead grandchild must not look alive
args = MODE == "cruby" ? ["-v", "#{ROOT}:/gem:ro"] : ["--platform", "linux/#{ARCH}", "-v", "#{BIN}:/spindle:ro"]
command = MODE == "cruby" ? "ruby -I/gem/lib /gem/exe/spindle" : "/spindle"
script = "echo 'web: sleep 30 & exit 3' >/tmp/P; (#{command} -f /tmp/P --timeout 5; echo status=$?) & exec sleep 8"
out, = run_cmd(ENGINE, "run", "--rm", *args, IMAGE, "sh", "-c", script)
check("10. zombie left by process 1", out.include?("status=3") && !out.include?("timeout reached"), out.lines.last.to_s.strip, failures)

if failures.empty?
  puts "ALL PID 1 CHECKS PASSED (#{MODE}/#{ARCH})"
else
  warn "FAILED (#{MODE}/#{ARCH}):\n  " + failures.join("\n  ")
  exit 1
end
