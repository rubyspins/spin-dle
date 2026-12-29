# frozen_string_literal: true
# strict: true

module Spindle
  # The `spindle` command.
  class CLI
    # Road kills its own stragglers 6 s after TERM, and Docker kills the container after 10.
    TIMEOUT = 8.0

    USAGE = <<~TEXT
      Usage: spindle [options] [name ...]   run every process in the Procfile, or the named ones
             spindle [options] check        check the Procfile and the env file

        -f FILE            the Procfile (default: Procfile)
        --env FILE         set the KEY=value lines of FILE for every process
        --timeout SECONDS  time to stop before being killed (default: 8)
        --version, --help
    TEXT

    def initialize
      @procfile = "Procfile"
      @env_file = nil
      @timeout = TIMEOUT
      @names = []
    end

    # Returns the exit status: 2 for a mistake in what it was given.
    def run(argv)
      return puts_and_succeed("spindle #{VERSION}") if argv.include?("--version")
      return puts_and_succeed(USAGE) if argv.include?("--help") || argv.include?("-h")

      parse(argv)
      entries = Procfile.parse(read(@procfile))
      env = @env_file ? EnvFile.parse(read(@env_file)) : {}
      return check(entries) if @names == ["check"]

      entries = select(entries)
      Supervisor.new(Output.new(entries.map(&:name), color?), @timeout).run(entries, env)
    rescue Error => e
      warn "spindle: #{e.message}"
      2
    end

    private

    def puts_and_succeed(text)
      puts text
      0
    end

    def parse(argv)
      args = argv.dup
      until args.empty?
        arg = args.shift
        case arg
        when "-f" then @procfile = value(arg, args)
        when "--env" then @env_file = value(arg, args)
        when "--timeout" then @timeout = seconds(value(arg, args))
        else
          raise Error, "unknown option #{arg} (see spindle --help)" if arg.start_with?("-")

          @names << arg
        end
      end
    end

    def value(option, args)
      raise Error, "#{option} needs a value" if args.empty?

      args.shift
    end

    def seconds(text)
      number = Float(text, exception: false)
      raise Error, "--timeout needs a number of seconds, not #{text}" if number.nil? || number.negative? || !number.finite?

      number
    end

    # As UTF-8 whatever the locale: containers often have none.
    def read(path)
      File.binread(path).force_encoding("UTF-8")
    rescue SystemCallError => e
      raise Error, "cannot read #{path}: #{e.message}"
    end

    def check(entries)
      puts "#{@procfile}: #{entries.map(&:name).join(", ")}"
      0
    end

    def select(entries)
      return entries if @names.empty?

      known = entries.map(&:name)
      unknown = @names - known
      raise Error, "no #{unknown.join(", ")} in #{@procfile}, which has #{known.join(", ")}" unless unknown.empty?

      entries.select { |entry| @names.include?(entry.name) }
    end

    def color? = $stdout.tty? && ENV.fetch("NO_COLOR", "").empty?
  end
end
