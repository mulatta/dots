# rbw with a stored session key

This package is `rbw` from nixpkgs with `bin/rbw` replaced by the wrapper and
`bin/rbw-session` added. Both run the real `rbw` by its store path, so `rbw`
still starts the `rbw-agent` that sits beside it. `pkgs.rbw` stays the plain
package, so nixpkgs packages that depend on it are not rebuilt. A consumer
that should go through the wrapper names this package. `home-manager/common.nix`
sets it as `programs.rbw.package`, which other Home Manager modules read, and
`packages/flake-module.nix` passes it to `email-sync` as `rbw`.

## Session key

rbw-ng prints a session key for `rbw unlock --password-stdin --session`. While
the vault is locked, `RBW_SESSION=<key>` unlocks it again without pinentry,
after `lock_timeout`, an agent restart, or a reboot. `rbw lock` ends the
session. `rbw-session init` asks for the master password once and stores the
key in the macOS keychain, or on Linux in a `systemd-creds` file sealed for the
user under `$XDG_CONFIG_HOME/rbw-session`. When the vault is locked and the
caller set no `RBW_SESSION`, the wrapper passes the stored key to `rbw`.

A caller without a controlling terminal, such as a launchd or systemd service
or a process started with `setsid`, also gets `RBW_NONINTERACTIVE=1`, so it
fails with `locked` instead of waiting on pinentry. A caller in a terminal
stays interactive when its stdin is a pipe, as for a git credential helper or
`echo x | rbw add`. rbw-ng hands pinentry the terminal of stdin, so in that
case the wrapper sets `RBW_TTY` to the terminal of stdout or stderr, unless the
caller set `RBW_TTY` itself.

A command that reads no entries leaves a locked vault locked. The wrapper
neither reads the stored key nor unlocks for `unlocked`, `status`, `profiles`,
`stop-agent`, `config`, `help`, `gen-completions`, `rbw` without a command, or
any command line with `-h`, `--help`, `-V` or `--version`, which make `rbw`
only print. `rbw unlocked` fails while the vault is locked, even with a stored
key, and a script that wants the stored key runs `rbw unlock`.

`rbw lock` and `rbw purge` end the session, so the wrapper deletes the stored
key before it runs them, unless a flag on the command line makes `rbw` only
print. Until `rbw-session init` stores a new key, `rbw unlock` asks for the
master password. `rbw-session lock` locks the vault and deletes the key.

A stored key dies when the master password changes on another device, or when
the real `rbw lock` runs past the wrapper. With `RBW_SESSION` set, rbw-ng never
falls back to pinentry, so before the wrapper passes the stored key it runs
`rbw unlock` once with the key, `RBW_NONINTERACTIVE=1` and
`RBW_ERROR_FORMAT=json`. If `rbw` answers `session_invalid`, the wrapper
deletes the key and runs the command without it: a terminal gets pinentry, and
a service fails with `locked` until `rbw-session init` stores a new key. Any
other failure keeps the key, and the command reports the error itself.

## Agent socket on macOS

macOS has no runtime directory, so `rbw` puts its agent socket under
`$TMPDIR/rbw-<uid>`. `nix develop` and direnv give each shell its own
`TMPDIR`, so `rbw` in a dev shell would start a second, locked agent. On macOS
`rbw-session` runs `rbw` with `TMPDIR` set to
`confstr(_CS_DARWIN_USER_TEMP_DIR)`, the per-user directory that launchd jobs
and terminals share. Linux uses `XDG_RUNTIME_DIR` and needs nothing.

Upstream reads `TMPDIR` on purpose since doy/rbw#37. Once TimotheFCN/rbw-ng#25
reaches nixpkgs, `rbw` finds that directory itself: drop the `TMPDIR` entry
from `current_platform` in `packages/rbw-session/src/rbw_session/platform.py`.
