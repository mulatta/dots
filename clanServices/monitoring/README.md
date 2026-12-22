# Monitoring

Collects host metrics and journals over Naru. Each agent runs the srvos telegraf mixin, adds the kernel's pressure stall information, and exposes Prometheus metrics on port 9273, accepted only from the server's Naru addresses. The server runs VictoriaMetrics, scrapes every agent once a minute, labels each target with `host` and `org = "dots"`, and keeps 30 days of samples. It also scrapes the hosts dure lists under the `sbee` owner, the SBEE Lab machines, which run the same telegraf mixin and admit taps on port 9273 over Naru; their targets carry `org = "sbee"`. The Rustic backup and nixpkgs age rules apply only to `org = "dots"`, since the lab backs up and deploys on its own schedule.

Each agent's fluent-bit reads the journal, collapses generated unit instances such as `session-42.scope` and `user@1000.service`, and posts JSON lines over HTTPS to VictoriaLogs on the server with `host` and `unit` as stream fields. It also sends a heartbeat every minute, so a host that goes quiet still shows that shipping works. A disk buffer of up to 256M holds logs while the server is unreachable. VictoriaLogs keeps 30 days within 15GiB.

vmalert evaluates srvos's alert rules, the dots rules for unreachable hosts, Rustic backups, memory pressure, nearly full swap, and a dure intermediate certificate that expires within 90 days, which cask's telegraf reads from its step-ca, and log rules for coredumps and for a host whose heartbeat stops, and sends alerts to a local Alertmanager. On a host that runs puppetroid, log rules also report an owner that logs without writing audit records, and audit ids with gaps. Root sessions and sudo there, which reach the phone without the owner's audit, are not alerted on; the Phone audit dashboard lists them from the journal. The audit rules match `unit`, which comes from journald's trusted `_SYSTEMD_UNIT`, because any process may log under the `puppetroid-audit` identifier. Alertmanager posts alerts to a Discord channel, and sends the always-firing `Watchdog` alert every five minutes to a healthchecks.io check, which reports to the same channel when the pings stop. The webhook URL and the ping URL are the prompted Clan vars `alertmanager-discord` and `alertmanager-healthchecks` on the server; `terraform/README.md` describes the check.

VictoriaMetrics, VictoriaLogs, and Alertmanager listen on loopback. nginx on the server answers HTTPS on port 443 over Naru, with a certificate for `<server>.n` from the Naru CA, and opens each path to one role: agents may only post to `/insert/`, and viewers read `/select/`, `/vmui/`, `/vmalert/`, `/api/v1/`, and `/alertmanager/`, with `/vmui/` and `/api/v1/` also under `/prometheus/`, where vmui sends its queries. `/api/v1/admin/`, `/api/v1/import`, and `/api/v1/write` are refused to everyone under both prefixes, and any other path returns 404. Port 80 is open only to cask, whose CA fetches the ACME challenge there. Viewers open `https://<server>.n/vmui/` for metrics, `https://<server>.n/select/vmui/` for logs, `https://<server>.n/vmalert/` for rule state, and `https://<server>.n/alertmanager/` for alerts. cask is a viewer so that `metrics.mulatta.io` can serve the same paths outside Naru, behind an oauth2-proxy login for members of the Kanidm group `monitoring_users`. Grafana on cask, at `grafana.mulatta.io`, reads the same server through `https://<server>.n` with the same login group, and its dashboards live in `machines/cask/modules/grafana`.

```nix
monitoring = {
  module.name = "monitoring";
  module.input = "self";
  roles.server.machines.taps = { };
  roles.agent.tags.nixos = { };
  roles.viewer.machines = {
    cask = { };
    rhesus = { };
  };
};
```

Naru rather than WireGuard carries the scrapes because the WireGuard controller is one of the monitored hosts.

The agent role takes every NixOS machine through the `nixos` tag, so a new machine is scraped and ships its journal without a change here. Every port the service opens is a `mulatta.reach` declaration naming the machines that may connect, and `server/front.nix` builds each path's allow list from the same role lists. The dots alert rules sit in the `dots` group of `server/alerts.nix`, and the log rules in its `logs` vmalert instance. The journal filter is built only after `journal_test.lua` passes.
