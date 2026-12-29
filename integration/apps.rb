#!/usr/bin/env ruby

# Stops a real app while it works: a Road server with a request under way, a SpinJobs worker
# and a SpinKick worker with a job each. All three must finish. Needs redis-server and the gems.
#   ruby integration/apps.rb build/bin/spindle           the app on CRuby
#   APP=native ruby integration/apps.rb build/bin/spindle   the app compiled with spinel
require "net/http"
require "socket"
require "tmpdir"

GEMS = %w[spin-road spin-off spin-jobs spin-kick].freeze
APP = File.join(__dir__, "apps", "app.rb")
COMMAND = ARGV.empty? ? [File.expand_path("../build/bin/spindle", __dir__)] : ARGV.dup

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
def free_port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }

def wait_until(what, seconds = 15)
  deadline = now + seconds
  until yield
    abort "timed out: #{what}" if now > deadline
    sleep 0.05
  end
end

def listening?(port)
  TCPSocket.new("127.0.0.1", port).close
  true
rescue SystemCallError
  false
end

def app_command(dir)
  includes = GEMS.flat_map { |name| ["-I", File.join(Gem::Specification.find_by_name(name).full_gem_path, "lib")] }
  return ["ruby", *includes, APP] unless ENV["APP"] == "native"

  binary = File.join(dir, "app")
  system("spinel", "--strict-require", *includes, APP, "-o", binary, exception: true)
  [binary]
end

# Returns what went wrong.
def stop_while_working(app, dir, signal, workers)
  port = free_port
  env = { "DB" => "#{dir}/#{signal}#{workers}.sqlite3", "PORT" => port.to_s, "WORKERS" => workers.to_s }
  system(env, *app, "enqueue", exception: true)
  File.write("#{dir}/Procfile", %w[web jobs kick].map { |role| "#{role}: exec #{app.join(" ")} #{role}\n" }.join)
  log = "#{dir}/log"
  pid = Process.spawn(env, *COMMAND, "-f", "#{dir}/Procfile", out: log, err: log)
  wait_until("server") { listening?(port) }
  answer = Thread.new { Net::HTTP.get(URI("http://127.0.0.1:#{port}/slow")) rescue $!.class.to_s } # rubocop:disable Style
  wait_until("work under way: #{File.read(log)}") { %w[request job kick].all? { |work| File.read(log).include?("#{work} started") } }
  from = now
  Process.kill(signal, pid)
  _, status = Process.wait2(pid)
  seconds = now - from
  text = File.read(log)
  problems = %w[job kick].reject { |work| text.include?("#{work} finished") }.map { |work| "#{work} was cut off" }
  problems << "the request got #{answer.value.inspect}" unless answer.value == "slow done"
  problems << "exit #{status.exitstatus.inspect}" unless status.exitstatus.zero?
  problems << "left behind: #{`pgrep -fl #{dir}`}" if system("pgrep", "-f", "#{dir}/app", out: File::NULL)
  puts "[#{problems.empty? ? "PASS" : "FAIL"}] SIG#{signal}, #{workers} web workers: #{format("%.2f", seconds)} s #{problems.join(", ")}"
  puts text unless problems.empty?
  problems
end

Dir.mktmpdir do |dir|
  redis_port = free_port
  ENV["REDIS_URL"] = "redis://127.0.0.1:#{redis_port}/0"
  redis = Process.spawn("redis-server", "--port", redis_port.to_s, "--bind", "127.0.0.1", "--save", "", "--dir", dir, out: File::NULL)
  begin
    wait_until("redis") { listening?(redis_port) }
    app = app_command(dir)
    problems = [["TERM", 1], ["TERM", 2], ["INT", 2]].flat_map { |signal, workers| stop_while_working(app, dir, signal, workers) }
    exit problems.empty?
  ensure
    Process.kill("TERM", redis)
    Process.wait(redis)
  end
end
