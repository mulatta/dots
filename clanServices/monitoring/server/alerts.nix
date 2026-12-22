{ agents }:
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  inherit (config.networking) hostName;
  alertmanagerPort = 9093;
  alertmanager = "http://127.0.0.1:${toString alertmanagerPort}/alertmanager";
  nixpkgsMaxAgeDays = 14;
  metrics = "http://127.0.0.1:8428";
  logs = "http://127.0.0.1:9428";
  backupJob = "rustic-backup-files-system";
  backedUp = lib.concatStringsSep "|" (
    lib.filter (name: self.nixosConfigurations.${name}.config.services.rustic.enable or false) agents
  );
  phoneHosts = lib.filter (
    name: self.nixosConfigurations.${name}.config.puppetroid.enable or false
  ) agents;
  phones = lib.concatStringsSep "|" phoneHosts;
  owner = ''{host=~"${phones}", unit="puppetroid.service"}'';
  audit = ''syslog_identifier:="puppetroid-audit"'';
  auditQuiet = toString (
    3
    * lib.foldl' lib.max 0 (
      map (name: self.nixosConfigurations.${name}.config.puppetroid.interval) phoneHosts
    )
  );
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

  alertRules = {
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
    TimerInactive = {
      expr = "systemd_timer_active == 0";
      for = "10m";
      annotations.description = "{{ $labels.timer }} on {{ $labels.host }} is not active, so {{ $labels.service }} no longer runs on schedule.";
    };
    # systemd restores a persistent timer's last trigger from disk when the timer starts, but a freshly loaded service has no timestamps.
    TimerJobUnfinished = {
      expr = "systemd_timer_last_trigger > systemd_timer_boot and (systemd_timer_last_finish > 0 or systemd_timer_last_trigger >= systemd_timer_active_since) and systemd_timer_last_trigger > systemd_timer_last_finish and time() - systemd_timer_last_trigger > 6 * 3600";
      annotations.description = "{{ $labels.timer }} on {{ $labels.host }} started {{ $labels.service }} over six hours ago and it has not finished; it is stuck or never started.";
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
      expr = ''x509_cert_expiry{san!=""} < (x509_cert_enddate - x509_cert_startdate) / 6'';
      annotations.description = "{{ $labels.source }} on {{ $labels.host }} serves a certificate for {{ $labels.common_name }} that expires in {{ $value | humanizeDuration }}. ACME renews a certificate once a third of its lifetime is left, so renewal has kept failing for half of that time. Read the acme-order-renew units on {{ $labels.host }}.";
    };
    SecurityTxtExpiring = {
      expr = "security_txt_expires - time() < 60 * 86400";
      annotations.description = "security.txt on {{ $labels.host }} expires in {{ $value | humanizeDuration }}. Raise expires in machines/cask/modules/nginx/mulatta-io.nix and deploy cask.";
    };
    RusticBackupMissing = {
      expr = ''count by (host) (up{job="telegraf", org="dots", host=~"${backedUp}"}) unless count by (host) (systemd_timer_active{timer="${backupJob}.timer"})'';
      for = "1h";
      annotations.description = "{{ $labels.host }} has no Rustic backup timer.";
    };
    SystemdServiceFailed = {
      expr = ''systemd_units_active_code{name!~"user@\\d+.service"} == 3'';
      annotations.description = "{{ $labels.name }} on {{ $labels.host }} has failed.";
    };
    OomKills = {
      expr = "increase(kernel_vmstat_oom_kill[5m]) > 0";
      annotations.description = "The OOM killer ended {{ $value | printf \"%.0f\" }} processes on {{ $labels.host }} in the last 5 minutes.";
    };
    Filesystem80percentFull = {
      expr = ''disk_used_percent{mode!="ro"} >= 80'';
      for = "10m";
      annotations.description = "{{ $labels.path }} on {{ $labels.host }} is {{ $value | printf \"%.0f\" }}% full.";
    };
    FilesystemInodesFull = {
      expr = "disk_inodes_free / disk_inodes_total < 0.10";
      for = "10m";
      annotations.description = "{{ $labels.path }} on {{ $labels.host }} has less than 10% of its inodes free.";
    };
    ZfsErrors = {
      expr = "zfs_arcstats_l2_io_error + zfs_dmu_tx_error + zfs_arcstats_l2_writes_error > 0";
      annotations.description = "ZFS on {{ $labels.host }} reports I/O or transaction errors.";
    };
    ZpoolErrors = {
      expr = "zpool_status_errors > 0";
      annotations.description = "Pool {{ $labels.name }} on {{ $labels.host }} reports errors.";
    };
    SmartErrors = {
      expr = ''smart_device_health_ok{enabled!="Disabled"} != 1'';
      annotations.description = "SMART reports {{ $labels.device }} on {{ $labels.host }} as unhealthy.";
    };
    UnusualDiskReadLatency = {
      expr = "rate(diskio_read_time[5m]) / rate(diskio_reads[5m]) > 100 and rate(diskio_reads[5m]) > 0";
      for = "15m";
      annotations.description = "Reads from {{ $labels.name }} on {{ $labels.host }} have taken over 100 ms each for 15 minutes.";
    };
    UnusualDiskWriteLatency = {
      expr = "rate(diskio_write_time[5m]) / rate(diskio_writes[5m]) > 100 and rate(diskio_writes[5m]) > 0";
      for = "15m";
      annotations.description = "Writes to {{ $labels.name }} on {{ $labels.host }} have taken over 100 ms each for 15 minutes.";
    };
    Reboot = {
      expr = "system_uptime < 300";
      annotations.description = "{{ $labels.host }} started less than 5 minutes ago.";
    };
    Ipv6DadCheck = {
      expr = "ipv6_dad_failures_count > 0";
      annotations.description = "{{ $labels.host }} has IPv6 addresses that failed duplicate address detection.";
    };
    NixpkgsOutOfDate = {
      expr = ''(time() - flake_input_last_modified{input="nixpkgs", org="dots"}) / 86400 > ${toString nixpkgsMaxAgeDays}'';
      annotations.description = "The nixpkgs on {{ $labels.host }} is over two weeks old; the weekly update-nixpkgs pull request was not merged and deployed.";
    };
    VmalertRuleErrors = {
      expr = "increase(vmalert_execution_errors_total[5m]) > 0";
      annotations.description = "vmalert on {{ $labels.host }} failed to evaluate a rule in the last 5 minutes.";
    };
    VmalertAlertmanagerErrors = {
      expr = "increase(vmalert_alerts_send_errors_total[5m]) > 0";
      annotations.description = "vmalert on {{ $labels.host }} failed to send alerts to Alertmanager in the last 5 minutes.";
    };
    MonitoringTooManyRestarts = {
      expr = ''changes(process_start_time_seconds{job=~"victoria-metrics|victorialogs|monitoring|telegraf"}[15m]) > 2'';
      annotations.description = "{{ $labels.job }} on {{ $labels.host }} restarted more than twice in 15 minutes.";
    };
  };
  metricsRules = pkgs.writers.writeYAML "rules.yaml" {
    groups = [
      {
        name = "dots";
        rules = lib.mapAttrsToList (
          alert: rule:
          {
            inherit alert;
            for = "2m";
          }
          // rule
        ) alertRules;
      }
    ];
  };
in
{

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
        rule = [ metricsRules ];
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
            {
              alert = "CollationVersionMismatch";
              expr = ''_time:10m unit:="postgresql.service" "version mismatch" | extract_regexp '(?P<kind>database|collation) "(?P<name>[^"]+)" has (a collation )?version mismatch' | stats by (host, kind, name) count() as warnings | filter warnings:>0'';
              annotations.description = "PostgreSQL on {{ $labels.host }} reports a {{ $labels.kind }} {{ $labels.name }} indexed under another collation version. Reindex what uses it, then run ALTER DATABASE ... REFRESH COLLATION VERSION or ALTER COLLATION ... REFRESH VERSION.";
            }
          ]
          ++ lib.optionals (phoneHosts != [ ]) [
            {
              alert = "PhoneAuditStopped";
              expr = "_time:1d ${owner} | stats by (host) count() if (${audit}) as records, count() if (_time:${auditQuiet}s ${audit}) as recent, count() if (_time:${auditQuiet}s !${audit}) as running | filter records:>0 recent:=0 running:>0 | fields host, recent";
              annotations.description = "puppetroid on {{ $labels.host }} has logged for ${auditQuiet} seconds without an audit record, though each scheduled reconcile run writes two.";
            }
            {
              alert = "PhoneAuditIdsMissing";
              expr = "_time:1h ${owner} ${audit} | unpack_json fields (id) | stats by (host) min(id) as first, max(id) as last, count_uniq(id) as seen | math last - first + 1 - seen as missing | filter missing:>0 | fields host, missing";
              # fluent-bit retries a failed chunk after later ones have arrived.
              for = "10m";
              annotations.description = "{{ $value }} audit ids from puppetroid on {{ $labels.host }} in the last hour are not in VictoriaLogs, or the ids started over. Compare with the audit file in /var/lib/puppetroid/audit on {{ $labels.host }}.";
            }
          ];
        }
      ];
    };
  };

  system.checks = [
    (pkgs.runCommand "vmalert-metrics-unittest" { } ''
      ln -s ${./alerts_test.yaml} alerts_test.yaml
      ln -s ${metricsRules} rules.yaml
      ${lib.getExe' config.services.vmalert.package "vmalert-tool"} unittest -files alerts_test.yaml
      touch $out
    '')
  ]
  ++ lib.mapAttrsToList (
    name: instance:
    let
      ruleFiles = map (
        file:
        let
          path = toString file;
        in
        if lib.hasPrefix "/etc/" path then
          config.environment.etc.${lib.removePrefix "/etc/" path}.source
        else
          path
      ) instance.settings.rule;
    in
    pkgs.runCommand "vmalert-${name}-dry-run" { } ''
      ${lib.getExe' config.services.vmalert.package "vmalert"} -dryRun \
        -rule.defaultRuleType=${instance.settings."rule.defaultRuleType" or "prometheus"} \
        ${lib.concatMapStringsSep " " (file: "-rule=${file}") ruleFiles}
      touch $out
    ''
  ) config.services.vmalert.instances;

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
