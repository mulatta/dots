{ servers }:
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  statusPort = 2020;
  journalFilter = pkgs.runCommand "journal.lua" { nativeBuildInputs = [ pkgs.luajit ]; } ''
    luajit ${./journal_test.lua} ${./journal.lua}
    cp ${./journal.lua} $out
  '';
  timers = pkgs.runCommand "timers.py" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python3 ${./timers_test.py} ${./timers.py}
    cp ${./timers.py} $out
  '';
  telegrafConfig = lib.last (
    lib.splitString " " config.systemd.services.telegraf.serviceConfig.ExecStart
  );
  smartctl = config.services.telegraf.extraConfig.inputs.smart.path_smartctl or null;
in
{
  imports = [ self.inputs.srvos.nixosModules.mixins-telegraf ];

  mulatta.reach.telegraf = {
    port = 9273;
    from = servers;
  };

  services.telegraf.extraConfig.inputs.kernel.collect = [ "psi" ];
  # Telegraf drops a metric not gathered again within this interval, and its default equals the 60s gather interval.
  services.telegraf.extraConfig.outputs.prometheus_client.expiration_interval = "180s";

  services.telegraf.extraConfig.inputs.exec = [
    {
      commands = [ "${lib.getExe pkgs.python3} ${timers} ${config.systemd.package}/bin/systemctl" ];
      data_format = "influx";
    }
  ];

  services.telegraf.extraConfig.inputs.prometheus = [
    { urls = [ "http://127.0.0.1:${toString statusPort}/api/v2/metrics/prometheus" ]; }
  ];

  services.fluent-bit = {
    enable = true;
    settings = {
      service = {
        flush = 1;
        log_level = "warn";
        http_server = "on";
        http_listen = "127.0.0.1";
        http_port = statusPort;
        "storage.path" = "/var/lib/fluent-bit/storage";
        "storage.sync" = "normal";
        "storage.backlog.mem_limit" = "16M";
      };
      pipeline = {
        inputs = [
          {
            name = "systemd";
            tag = "journal";
            db = "/var/lib/fluent-bit/journal.db";
            read_from_tail = "on";
            max_entries = 1000;
            strip_underscores = "off";
            "storage.type" = "filesystem";
          }
          {
            name = "dummy";
            tag = "heartbeat";
            dummy = builtins.toJSON {
              MESSAGE = "heartbeat";
              host = config.networking.hostName;
              unit = "fluent-bit-heartbeat";
            };
            interval_sec = 60;
          }
        ];
        filters = [
          {
            name = "lua";
            match = "journal";
            script = "${journalFilter}";
            call = "journal";
          }
        ];
        outputs = [
          {
            name = "http";
            match = "*";
            host = "${lib.head servers}.n";
            port = 443;
            tls = "on";
            "tls.verify" = "on";
            "tls.ca_file" = "/etc/ssl/certs/ca-certificates.crt";
            uri = "/insert/jsonline?_stream_fields=host,unit&_msg_field=MESSAGE&_time_field=date";
            format = "json_lines";
            json_date_key = "date";
            json_date_format = "iso8601";
            compress = "gzip";
            "storage.total_limit_size" = "256M";
          }
        ];
      };
    };
  };

  systemd.services.fluent-bit.serviceConfig.StateDirectory = "fluent-bit";

  system.checks = [
    (pkgs.runCommand "fluent-bit-dry-run" { } ''
      ${lib.getExe config.services.fluent-bit.package} -c ${config.services.fluent-bit.configurationFile} --dry-run
      touch $out
    '')
    (pkgs.runCommand "telegraf-config-check" { } ''
      substitute ${telegrafConfig} config.toml ${
        lib.optionalString (smartctl != null) (
          lib.escapeShellArgs [
            "--replace-fail"
            "path_smartctl = \"${smartctl}\""
            "path_smartctl = \"${config.security.wrappers.${baseNameOf smartctl}.source}\""
          ]
        )
      }
      ${lib.getExe config.services.telegraf.package} config check --config config.toml
      touch $out
    '')
  ];
}
