{ agents, viewers }:
{
  config,
  ...
}:
let
  port = 9428;
in
{
  services.victorialogs = {
    enable = true;
    listenAddress = ":${toString port}";
    extraOptions = [
      "-retentionPeriod=30d"
      "-retention.maxDiskSpaceUsageBytes=15GiB"
      "-loggerLevel=WARN"
    ];
  };

  mulatta.reach.victorialogs = {
    inherit port;
    from = agents ++ viewers;
  };

  services.victoriametrics.prometheusConfig.scrape_configs = [
    {
      job_name = "victorialogs";
      scrape_interval = "60s";
      static_configs = [
        {
          targets = [ "127.0.0.1:${toString port}" ];
          labels = {
            host = config.networking.hostName;
            org = "dots";
          };
        }
      ];
    }
  ];
}
