# One program with three roles, for integration/apps.rb: web, jobs and kick. `enqueue` adds a job for each worker.
require "road"
require "road/server"
require "spinoff/sqlite"
require "spin_jobs"
require "spin_kick"

$stdout.sync = true

class App < Road
  get "/slow" do
    puts "request started"
    sleep 1.5
    text "slow done"
  end
end

class Slow
  def perform(job)
    puts "#{job.payload} started"
    sleep 1.5
    puts "#{job.payload} finished"
  end
end

def database = Spinoff.sqlite(ENV.fetch("DB"), journal_mode: "wal", busy_timeout: 2000)
def redis = SpinKick.connect(ENV.fetch("REDIS_URL"))

case ARGV.fetch(0)
when "web"
  Road::Server.from_env(App.handler).run
when "jobs"
  SpinJobs::Worker.new(SpinJobs::Queue.new(database), SpinJobs::Registry.new.register("slow", Slow.new)).run
when "kick"
  SpinKick::Worker.new(SpinKick::Queue.new(redis), SpinKick::Registry.new.register("slow", Slow.new)).run
when "enqueue"
  db = database
  SpinJobs.install(db)
  SpinJobs::Queue.new(db).enqueue("one", "slow", "job")
  SpinKick::Queue.new(redis).enqueue("one-#{Process.pid}", "slow", "kick")
end
