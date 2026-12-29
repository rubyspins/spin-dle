# spindle

One command that runs all of your app's processes: the server, the job workers, the frontend. It
labels their output and stops them together.

```sh
gem install spin-dle   # RubyGems had this spelling free; the command is spindle
```

```
# Procfile
web: bundle exec ruby server.rb
jobs: bundle exec ruby worker.rb
```

```
$ spindle
spindle | started web (pid 4101)
spindle | started jobs (pid 4102)
web     | listening on http://127.0.0.1:4592
```

It reads the same `Procfile` as Foreman, runs programs in any language, and also compiles to one native
binary with [Spinel](https://github.com/matz/spinel), so a container needs no Ruby.

## Use

| Command | |
| --- | --- |
| `spindle` | run everything |
| `spindle web jobs` | run some |
| `spindle check` | check the files and run nothing |

| Option | |
| --- | --- |
| `-f FILE` | another Procfile |
| `--env FILE` | set the `KEY=value` lines of FILE, over what is already set. `.env` is read only if you ask |
| `--timeout SECONDS` | time to stop before being killed (8) |

Names are in color on a terminal, unless `NO_COLOR` is set.

## Stopping

When one process ends, spindle stops the others and exits with its status, so a container restarts as a
whole. Ctrl-C, TERM, HUP and QUIT stop everything and exit with 0.

Every process group gets TERM, also for Ctrl-C, so [Road](https://github.com/rubyspins/spin-road) finishes
its requests and [SpinJobs](https://github.com/rubyspins/spin-jobs) and
[SpinKick](https://github.com/rubyspins/spin-kick) finish the job they are on. What is left after the
timeout, or at a second Ctrl-C, is killed. If your jobs run longer than 8 seconds, raise `--timeout`, and
your container's own stop timeout with it (10 seconds in Docker).

| Exit status | |
| --- | --- |
| 0 | stopped by a signal, all in time |
| the process's own, or 128 + its signal | one ended by itself |
| 137, 130 | some were killed: after the timeout, at a second Ctrl-C |
| 141 | nobody reads spindle's output any more |
| 2 | a mistake in the options, the Procfile or the env file |

## In a container

spindle can be process 1: it passes signals on and collects orphaned processes, so you need no `--init`.
Build a static binary of about 1 MB from a checkout, with Spinel and Docker:

```sh
bin/build-linux amd64   # or arm64: build/linux-amd64/spindle
```

```dockerfile
FROM alpine:3.21
COPY spindle Procfile app /app/
WORKDIR /app
CMD ["./spindle"]
```

## Limits

- No restarting of a process that ended, no ready-made binaries, no `PORT` assignment and no `web=3` scaling.
- Processes get no keyboard input.
- A process that leaves its group (`setsid`, a daemon) is not stopped, except by the container's end.
- No Windows.

`bin/verify`, `bin/lint` and `bin/strict` check a change. See [CONTRIBUTING.md](CONTRIBUTING.md).

MIT license.
