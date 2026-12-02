let
  metrics = {
    type = "prometheus";
    uid = "victoriametrics";
  };
  logs = {
    type = "victoriametrics-logs-datasource";
    uid = "victorialogs";
  };
  hosts = ''host=~"$host"'';
  series = id: title: unit: expr: x: y: {
    inherit id title;
    type = "timeseries";
    datasource = metrics;
    gridPos = {
      inherit x y;
      w = 12;
      h = 8;
    };
    fieldConfig.defaults.unit = unit;
    targets = [
      {
        refId = "A";
        datasource = metrics;
        inherit expr;
        legendFormat = "{{host}}";
      }
    ];
  };
in
{
  uid = "dots-hosts";
  title = "Hosts";
  tags = [ "dots" ];
  timezone = "browser";
  schemaVersion = 39;
  time = {
    from = "now-24h";
    to = "now";
  };
  templating.list = [
    {
      name = "host";
      type = "query";
      datasource = metrics;
      query = "label_values(up, host)";
      refresh = 2;
      multi = true;
      includeAll = true;
      current = {
        text = "All";
        value = "$__all";
      };
    }
  ];
  panels = [
    {
      id = 1;
      title = "Up";
      type = "stat";
      datasource = metrics;
      gridPos = {
        x = 0;
        y = 0;
        w = 24;
        h = 4;
      };
      targets = [
        {
          refId = "A";
          datasource = metrics;
          expr = ''up{job="telegraf", ${hosts}}'';
          legendFormat = "{{host}}";
        }
      ];
    }
    (series 2 "Load per CPU" "none" "system_load1{${hosts}} / system_n_cpus{${hosts}}" 0 4)
    (series 3 "Memory used" "percent" "mem_used_percent{${hosts}}" 12 4)
    (series 4 "Root disk used" "percent" ''disk_used_percent{path="/", ${hosts}}'' 0 12)
    (series 5 "Swap used" "percent" "swap_used_percent{${hosts}}" 12 12)
    {
      id = 6;
      title = "Errors";
      type = "logs";
      datasource = logs;
      gridPos = {
        x = 0;
        y = 20;
        w = 24;
        h = 12;
      };
      targets = [
        {
          refId = "A";
          datasource = logs;
          expr = ''host:~"$host" priority:<=3'';
          queryType = "instant";
        }
      ];
    }
  ];
}
