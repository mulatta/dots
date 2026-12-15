{
  config,
  lib,
  ...
}:
let
  cfg = config.services.neo4j;
  boltPort = 7687;
  httpPort = 7474;
in
{
  config = lib.mkIf cfg.enable {
    disko.devices.zpool.zroot.datasets."neo4j" = {
      type = "zfs_fs";
      mountpoint = "/var/lib/neo4j";
      options = {
        compression = "lz4";
        recordsize = "16K";
        "com.sun:auto-snapshot" = "true";
      };
    };

    services.neo4j = {
      directories = {
        home = "/var/lib/neo4j";
        data = "/var/lib/neo4j/data";
      };

      extraServerConfig = ''
        dbms.memory.heap.initial_size=2g
        dbms.memory.heap.max_size=6g
        dbms.memory.pagecache.size=8g

        dbms.usage_report.enabled=false

        dbms.transaction.timeout=60s

        db.logs.query.enabled=INFO
        db.logs.query.threshold=1s
      '';

      defaultListenAddress = "::";

      bolt = {
        enable = true;
        listenAddress = "[::]:${toString boltPort}";
        tlsLevel = "DISABLED";
      };

      http = {
        enable = true;
        listenAddress = "[::]:${toString httpPort}";
      };

      https.enable = false;
    };

    # ZFS auto-creates the dataset root-owned; reset it to the service user.
    systemd.tmpfiles.rules = [
      "Z /var/lib/neo4j 0750 neo4j neo4j -"
    ];

    mulatta.reach = {
      neo4j-http = {
        port = httpPort;
        from = "mesh";
      };
      neo4j-bolt = {
        port = boltPort;
        from = "mesh";
      };
    };
  };
}
