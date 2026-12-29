require "spindle"

def error(text)
  yield
  puts "#{text}: missed"
rescue Spindle::Error => e
  puts "#{text}: #{e.message}"
end

puts "version=#{Spindle::VERSION}"
puts "init_count=#{Spindle.init_count}"

entries = Spindle::Procfile.parse("# app\n\nweb: bin/server --bind 0.0.0.0:80\n  jobs :  work  \nルビー: echo こんにちは")
entries.each { |entry| puts "[#{entry.name}] [#{entry.command}]" }

error("no colon") { Spindle::Procfile.parse("web: a\n\njobs") }
error("no name") { Spindle::Procfile.parse(": a") }
error("no command") { Spindle::Procfile.parse("web:") }
error("duplicate") { Spindle::Procfile.parse("web: a\nweb: b") }
error("empty") { Spindle::Procfile.parse("# nothing\n") }

env = Spindle::EnvFile.parse(<<~'ENV')
  # settings
  PLAIN=a b # c

  export EXPORTED=1
  SINGLE='a\n"b"'
  DOUBLE="a\n\"b\" \\"
  EMPTY=
  URL=postgres://h/db?x=1
ENV
env.each { |key, value| puts "#{key}=#{value.inspect}" }

error("env without =") { Spindle::EnvFile.parse("A=1\nsecret") }
error("env bad key") { Spindle::EnvFile.parse("1A=secret") }

cli = Spindle::CLI.new
puts "status=#{cli.run(["--version"])}"
puts "status=#{Spindle::CLI.new.run(["--help"])}"
