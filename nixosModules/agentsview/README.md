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

`mcp.enable` adds `agentsview-mcp`, an MCP server over HTTP on `127.0.0.1:<mcp.port>`.
It checks its own token, `mcp.authTokenFile`, and calls the API with the main token, so a
client holding the MCP token reaches only the read-only MCP tools. `mcp.listen` adds an
nginx relay for clients on other machines, serving only the `mcp.allow` addresses. The MCP
SDK refuses a request whose Host is not loopback, so the relay forwards the upstream
address as Host.

`relay.enable` adds an nginx virtual host for a peer that authenticates users itself, such
as an oauth2-proxy. It serves only the `relay.allow` addresses and adds the API token from
`relay.authHeaderFile` to every request. agentsview lets any origin through on a request
that carries the token, so the relay refuses a request whose Origin is set and is not
`settings.public_url`. It also sends `X-Forwarded-For`, which keeps agentsview from
treating a relayed request as a local one.

The module opens no firewall ports. The machine configuration opens them per interface.
