let
  logs = {
    type = "victoriametrics-logs-datasource";
    uid = "victorialogs";
  };
in
{
  uid = "dots-puppetroid";
  title = "Phone audit";
  tags = [ "dots" ];
  timezone = "browser";
  schemaVersion = 39;
  time = {
    from = "now-24h";
    to = "now";
  };
  panels = [
    {
      id = 1;
      title = "Audit records";
      type = "logs";
      datasource = logs;
      gridPos = {
        x = 0;
        y = 0;
        w = 24;
        h = 24;
      };
      options.sortOrder = "Descending";
      targets = [
        {
          refId = "A";
          datasource = logs;
          expr = ''{unit="puppetroid.service"} syslog_identifier:="puppetroid-audit" | unpack_json'';
          queryType = "instant";
        }
      ];
    }
    {
      id = 2;
      title = "Root and sudo";
      type = "logs";
      datasource = logs;
      gridPos = {
        x = 0;
        y = 24;
        w = 24;
        h = 12;
      };
      options.sortOrder = "Descending";
      targets = [
        {
          refId = "A";
          datasource = logs;
          expr = ''{host="pint"} ("session opened for user root" or (syslog_identifier:="sudo" "COMMAND="))'';
          queryType = "instant";
        }
      ];
    }
  ];
}
