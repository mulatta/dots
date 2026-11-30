# Monitoring

Collects host metrics over Naru. Each agent runs the srvos telegraf mixin and exposes Prometheus metrics on port 9273, accepted only from the server's Naru addresses. The server runs VictoriaMetrics on loopback, scrapes every agent once a minute, labels each target with `host` and `org = "dots"`, and keeps 30 days of samples.

```nix
monitoring = {
  module.name = "monitoring";
  module.input = "self";
  roles.server.machines.taps = { };
  roles.agent.tags.monitored = { };
};
```

Naru rather than WireGuard carries the scrapes because the WireGuard controller is one of the monitored hosts.
