{ agents }:
{ self, lib, ... }:
let
  sbee =
    lib.filterAttrs (_: host: host.owner == "sbee")
      (import self.inputs.dure { inherit lib; }).hosts;
in
{
  services.victoriametrics = {
    enable = true;
    listenAddress = "127.0.0.1:8428";
    retentionPeriod = "30d";
    extraOptions = [
      "-selfScrapeInterval=60s"
      "-vmalert.proxyURL=http://127.0.0.1:8880"
    ];
    prometheusConfig.scrape_configs = [
      {
        job_name = "telegraf";
        scrape_interval = "60s";
        honor_labels = true;
        static_configs =
          map (name: {
            targets = [ "${self.nixosConfigurations.${name}.config.networking.naru.ipv4}:9273" ];
            labels = {
              host = name;
              org = "dots";
            };
          }) agents
          ++ lib.mapAttrsToList (name: host: {
            targets = [ "${host.nets.naru.ip4.addr}:9273" ];
            labels = {
              host = name;
              org = "sbee";
            };
          }) sbee;
      }
    ];
  };
}
