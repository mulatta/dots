# Monitoring

Collects host metrics and journals over Naru. Each agent runs the srvos telegraf mixin and exposes Prometheus metrics on port 9273, accepted only from the server's Naru addresses. The server runs VictoriaMetrics, scrapes every agent once a minute, labels each target with `host` and `org = "dots"`, and keeps 30 days of samples.

Each agent's fluent-bit reads the journal, collapses generated unit instances such as `session-42.scope` and `user@1000.service`, and posts JSON lines to VictoriaLogs on the server with `host` and `unit` as stream fields. A disk buffer of up to 256M holds logs while the server is unreachable. VictoriaLogs keeps 30 days within 15GiB and accepts connections on port 9428 only from agents and viewers; viewers open its UI at `http://<server>.n:9428/select/vmui/`.

vmalert evaluates srvos's alert rules, the dots rules for unreachable hosts and Rustic backups, and log rules for coredumps and stalled log shipping, and sends alerts to a local Alertmanager. Alertmanager has no receiver yet, so alerts stay on the server; a `Watchdog` alert is always firing. VictoriaMetrics and Alertmanager accept connections only from viewers. Viewers open VictoriaMetrics at `http://<server>.n:8428/vmui/`, vmalert under `/vmalert/` on the same port, and Alertmanager at `http://<server>.n:9093/`.

```nix
monitoring = {
  module.name = "monitoring";
  module.input = "self";
  roles.server.machines.taps = { };
  roles.agent.tags.monitored = { };
  roles.viewer.machines.rhesus = { };
};
```

Naru rather than WireGuard carries the scrapes because the WireGuard controller is one of the monitored hosts.

The `monitored` tag holds every NixOS machine not tagged `retired`, so a new machine is scraped and ships its journal without a change here. Every port the service opens is a `mulatta.reach` declaration naming the machines that may connect. The dots alert rules sit in the `dots` group of `server/alerts.nix`, and the log rules in its `logs` vmalert instance. The journal filter is built only after `journal_test.lua` passes. Deleting metrics needs a key that each VictoriaMetrics start generates and nobody holds.
