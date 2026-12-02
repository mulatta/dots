{ agents, viewers }:
{
  lib,
  pkgs,
  self,
  ...
}:
let
  port = 8428;
  deleteKey = "/run/victoriametrics/delete-auth-key";
in
{
  services.victoriametrics = {
    enable = true;
    listenAddress = ":${toString port}";
    retentionPeriod = "30d";
    extraOptions = [
      "-selfScrapeInterval=60s"
      "-vmalert.proxyURL=http://127.0.0.1:8880"
      "-deleteAuthKey=file://${deleteKey}"
    ];
    prometheusConfig.scrape_configs = [
      {
        job_name = "telegraf";
        scrape_interval = "60s";
        honor_labels = true;
        static_configs = map (name: {
          targets = [ "${self.nixosConfigurations.${name}.config.networking.naru.ipv4}:9273" ];
          labels = {
            host = name;
            org = "dots";
          };
        }) agents;
      }
    ];
  };

  systemd.services.victoriametrics.serviceConfig.ExecStartPre = [
    (pkgs.writeShellScript "victoriametrics-delete-key" ''
      set -eu
      umask 077
      # The unit's DevicePolicy=strict hides /dev/urandom; openssl uses getrandom.
      ${lib.getExe pkgs.openssl} rand -hex 32 > ${deleteKey}
      test -s ${deleteKey}
    '')
  ];

  mulatta.reach.victoriametrics = {
    inherit port;
    from = viewers;
  };
}
