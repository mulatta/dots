{
  config,
  self,
  ...
}:
let
  inherit (config.networking) hostName;
  alertmanagerPort = 9093;
  alertmanager = "http://127.0.0.1:${toString alertmanagerPort}/alertmanager";
  metrics = "http://127.0.0.1:8428";
  logs = "http://127.0.0.1:9428";
  backupJob = "rustic-backup-files-system";
  credential = name: "/run/credentials/alertmanager.service/${name}";
  prompted = description: file: {
    prompts.${file} = {
      inherit description;
      type = "hidden";
    };
    files.${file}.secret = true;
    script = ''
      cp "$prompts/${file}" "$out/${file}"
    '';
  };
  vars = config.clan.core.vars.generators;
in
{
  imports = [ self.inputs.srvos.nixosModules.roles-prometheus ];

  services.prometheus.enable = false;

  srvos.prometheus.ruleGroups = {
    srvosAlerts.alertRules = {
      PrometheusNotConnectedToAlertmanager.enable = false;
      PrometheusRuleEvaluationFailures.enable = false;
      PrometheusTemplateExpansionFailures.enable = false;
      # srvos derives the host from the instance address, which is a Naru IP here.
      TelegrafDown.enable = false;
      # Swap fills with pages pushed out long ago, and zram keeps them compressed
      # in memory, so its share says nothing about pressure now.
      SwapUsing30Percent.enable = false;
    };

    dots.alertRules = {
      Watchdog = {
        expr = "vector(1)";
        for = "0m";
        annotations.description = "Always firing; its absence means the alerting pipeline is broken.";
      };
      HostDown = {
        expr = ''up{job="telegraf"} == 0'';
        for = "5m";
        annotations.description = "{{ $labels.host }} has not answered a scrape for 5 minutes.";
      };
      RusticBackupFailed = {
        expr = ''task_exit_status{name="${backupJob}"} != 0'';
        annotations.description = "The last Rustic backup on {{ $labels.host }} failed.";
      };
      RusticBackupStale = {
        expr = ''time() - task_last_run{name="${backupJob}"} > 36 * 3600'';
        annotations.description = "Rustic on {{ $labels.host }} has not finished a backup for 36 hours.";
      };
      MemoryPressure = {
        expr = ''pressure_avg300{resource="memory", type="full"} > 10'';
        for = "10m";
        annotations.description = "Every task on {{ $labels.host }} waited for memory {{ $value | printf \"%.0f\" }}% of the last five minutes.";
      };
      SwapAlmostFull = {
        expr = "mem_swap_total - (mem_swap_cached + mem_swap_free) > mem_swap_total * 0.9";
        for = "15m";
        annotations.description = "{{ $labels.host }} has used 90% of its swap for 15 minutes; the next allocation that does not fit ends in the OOM killer.";
      };
      DureIntermediateExpiring = {
        expr = ''x509_cert_expiry{common_name="dure intermediate ca"} < 90 * 86400'';
        annotations.description = "The dure intermediate certificate expires in {{ $value | humanizeDuration }}. Run `inv renew-intermediate` from a dots checkout that can decrypt the root key.";
      };
      ServedCertificateExpiring = {
        expr = ''x509_cert_expiry{san!=""} < 14 * 86400'';
        annotations.description = "{{ $labels.source }} on {{ $labels.host }} serves a certificate for {{ $labels.common_name }} that expires in {{ $value | humanizeDuration }}. ACME renews 30 days before expiry, so renewal has failed for over two weeks. Read the acme-order-renew units on {{ $labels.host }}.";
      };
      SecurityTxtExpiring = {
        expr = "security_txt_expires - time() < 60 * 86400";
        annotations.description = "security.txt on {{ $labels.host }} expires in {{ $value | humanizeDuration }}. Raise expires in machines/cask/modules/nginx/mulatta-io.nix and deploy cask.";
      };
      RusticBackupNeverReported = {
        expr = ''count by (host) (up{job="telegraf"}) unless count by (host) (task_last_run{name="${backupJob}"})'';
        for = "36h";
        annotations.description = "{{ $labels.host }} has reported no Rustic backup for 36 hours.";
      };
    };
  };

  services.vmalert.instances = {
    metrics = {
      enable = true;
      settings = {
        "datasource.url" = metrics;
        "remoteWrite.url" = metrics;
        "remoteRead.url" = metrics;
        "notifier.url" = [ alertmanager ];
        httpListenAddr = "127.0.0.1:8880";
        "external.url" = "https://${hostName}.n";
        "external.alert.source" = "vmui/#/?g0.expr={{.Expr|queryEscape}}";
        rule = config.services.prometheus.ruleFiles;
      };
    };

    logs = {
      enable = true;
      settings = {
        "datasource.url" = logs;
        "remoteWrite.url" = metrics;
        "remoteRead.url" = metrics;
        "notifier.url" = [ alertmanager ];
        httpListenAddr = "127.0.0.1:8881";
        "rule.defaultRuleType" = "vlogs";
        "external.url" = "https://${hostName}.n";
        "external.alert.source" = "select/vmui/#/?query={{.Expr|queryEscape}}";
      };
      rules.groups = [
        {
          name = "logs";
          type = "vlogs";
          interval = "1m";
          rules = [
            {
              alert = "Coredumps";
              # Nix build sandboxes crash on purpose in test suites.
              expr = ''_time:10m unit:="systemd-coredump@.service" "core dumped" !"/build/" | stats by (host) count() as coredumps | filter coredumps:>0'';
              annotations.description = "{{ $labels.host }} dumped core {{ $value }} times in 10 minutes.";
            }
            {
              alert = "LogIngestStalled";
              expr = ''_time:1d {unit="fluent-bit-heartbeat"} | stats by (host) count() as total, count() if (_time:5m) as recent | filter total:>0 recent:=0 | fields host, recent'';
              for = "5m";
              annotations.description = "{{ $labels.host }} has shipped no fluent-bit heartbeat for 5 minutes.";
            }
          ];
        }
      ];
    };
  };

  services.prometheus.alertmanager = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = alertmanagerPort;
    webExternalUrl = "https://${hostName}.n/alertmanager/";
    # A single Alertmanager has no peers; the gossip port listens on every address by default.
    extraFlags = [ "--cluster.listen-address=" ];
    configuration = {
      route = {
        receiver = "discord";
        group_by = [
          "alertname"
          "host"
        ];
        routes = [
          {
            matchers = [ ''alertname="Watchdog"'' ];
            receiver = "healthchecks";
            group_wait = "0s";
            group_interval = "5m";
            repeat_interval = "5m";
          }
        ];
      };
      receivers = [
        {
          name = "discord";
          discord_configs = [ { webhook_url_file = credential "discord-webhook-url"; } ];
        }
        {
          name = "healthchecks";
          webhook_configs = [
            {
              url_file = credential "healthchecks-ping-url";
              send_resolved = false;
            }
          ];
        }
      ];
    };
  };

  clan.core.vars.generators = {
    alertmanager-discord = prompted "Discord webhook URL of the alert channel" "webhook-url";
    alertmanager-healthchecks = prompted "healthchecks.io ping URL of taps-alertmanager-watchdog" "ping-url";
  };

  systemd.services = {
    alertmanager.serviceConfig.LoadCredential = [
      "discord-webhook-url:${vars.alertmanager-discord.files.webhook-url.path}"
      "healthchecks-ping-url:${vars.alertmanager-healthchecks.files.ping-url.path}"
    ];
    vmalert-metrics = {
      after = [ "victoriametrics.service" ];
      wants = [ "victoriametrics.service" ];
    };
    vmalert-logs = {
      after = [
        "victorialogs.service"
        "victoriametrics.service"
      ];
      wants = [
        "victorialogs.service"
        "victoriametrics.service"
      ];
    };
  };

  services.victoriametrics.prometheusConfig.scrape_configs = [
    {
      job_name = "monitoring";
      scrape_interval = "60s";
      static_configs = [
        {
          targets = [
            "127.0.0.1:8880"
            "127.0.0.1:8881"
          ];
          labels = {
            host = hostName;
            org = "dots";
          };
        }
      ];
    }
    {
      job_name = "alertmanager";
      scrape_interval = "60s";
      metrics_path = "/alertmanager/metrics";
      static_configs = [
        {
          targets = [ "127.0.0.1:${toString alertmanagerPort}" ];
          labels = {
            host = hostName;
            org = "dots";
          };
        }
      ];
    }
  ];
}
