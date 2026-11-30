# Monitoring

Collects host metrics and journals over Naru. Each agent runs the srvos telegraf mixin and exposes Prometheus metrics on port 9273, accepted only from the server's Naru addresses. The server runs VictoriaMetrics on loopback, scrapes every agent once a minute, labels each target with `host` and `org = "dots"`, and keeps 30 days of samples.

Each agent's fluent-bit reads the journal, collapses generated unit instances such as `session-42.scope` and `user@1000.service`, and posts JSON lines to VictoriaLogs on the server with `host` and `unit` as stream fields. A disk buffer of up to 256M holds logs while the server is unreachable. VictoriaLogs keeps 30 days within 15GiB and accepts connections on port 9428 only from agents and viewers; viewers open its UI at `http://<server>.n:9428/select/vmui/`.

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
