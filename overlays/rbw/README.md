# rbw agent socket on macOS

`rbw` finds its agent through a socket in the runtime directory. macOS has
none, so `rbw` falls back to `$TMPDIR/rbw-<uid>`. `nix develop` and direnv set
`TMPDIR` to a new directory for each shell, so an `rbw` run inside a dev shell
starts a second, locked agent and asks for the master password again. Agents
from closed shells keep running.

The wrapper runs `rbw` with `TMPDIR` set to `getconf DARWIN_USER_TEMP_DIR`, the
per-user directory that launchd jobs and plain terminals already get. The agent
inherits it from `rbw`. Linux is untouched: `rbw` uses `XDG_RUNTIME_DIR` there.

Upstream reads `TMPDIR` on purpose since doy/rbw#37, for systems where `/tmp`
is not writable. Drop this overlay once rbw-ng resolves the macOS directory
itself, for example through `confstr(_CS_DARWIN_USER_TEMP_DIR)`.
