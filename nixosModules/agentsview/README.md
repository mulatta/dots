# agentsview

`services.agentsview` runs [agentsview](https://github.com/kenn-io/agentsview) as a
session archive for coding-agent sessions from several machines. The package defaults to
the `llm-agents` build with CJK character search.

```nix
services.agentsview = {
  enable = true;
  host = "<wireguard address>";
  authTokenFile = config.clan.core.vars.generators.agentsview.files.auth-token.path;
  hosts = {
    psi.publicKey = "ssh-ed25519 AAAA... agentsview-push@psi";
  };
};
```

Each machine pushes its own session directories here. The archive holds no credential for
any of them. A host logs in as `agentsview-inbox` with the key listed under `hosts`, and
`rrsync -wo` confines that key to writing below `/var/lib/agentsview-inbox/<name>`. The
inbox mirrors the host's home, so a push copies paths relative to `$HOME`:

```sh
cd && rsync -aR --delay-updates --chmod=D2750,F0640 \
  ./.claude/projects/ ./.codex/sessions/ ./.codex/archived_sessions/ ./.pi/agent/sessions/ \
  agentsview-inbox@<archive>:
```

`home-manager/modules/agentsview-push.nix` runs that push on a timer and keeps its key in
`$XDG_STATE_HOME/agentsview-push`.

The module reads those four roots through `session_sources` and labels their sessions with
the machine key `md5(<name>)`. Removing a pushed file does not remove the archived session.

agentsview writes `config.toml` itself. It generates `cursor_secret` and stores Settings
page edits there. The module merges `settings` over that file on every start, so managed
keys win and the rest survive. Settings page edits to managed keys are lost on restart.

Authentication is a single bearer token. agentsview has no OIDC, user accounts, or scoped
tokens. A token holder can change the terminal command and start it through session
resume, which runs as the `agentsview` service user. A non-loopback `host` requires
`authTokenFile`.

The module opens no firewall ports. The machine configuration opens them per interface.
