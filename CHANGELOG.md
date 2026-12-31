# Changelog

## 0.1.1

- The gem's files have no `# frozen_string_literal: true`: run Ruby with `--enable-frozen-string-literal` to freeze string literals, as Spinel does.

## 0.1.0

First release: `spindle` runs every process in a `Procfile`, on CRuby and as a native binary.

- `spindle` starts everything, `spindle web jobs` starts some, and `spindle check` checks the files. Options: `-f`, `--env` and `--timeout`.
- Each line of output gets the name of its process, in color on a terminal.
- When one process ends, the others are stopped and `spindle` exits with its status.
- Stopping sends TERM to every process group, then KILL after 8 seconds or on a second Ctrl-C.
- As process 1 in a container it passes signals on and collects orphaned processes.
