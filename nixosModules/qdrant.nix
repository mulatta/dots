{
  config,
  lib,
  ...
}:
let
  cfg = config.services.qdrant;
  httpPort = 6333;
  grpcPort = 6334;
in
{
  config = lib.mkIf cfg.enable {
    users.users.qdrant = {
      isSystemUser = true;
      group = "qdrant";
      home = "/var/lib/qdrant";
    };
    users.groups.qdrant = { };

    systemd.services.qdrant.serviceConfig.DynamicUser = lib.mkForce false;
    systemd.services.qdrant.serviceConfig.User = "qdrant";
    systemd.services.qdrant.serviceConfig.Group = "qdrant";

    disko.devices.zpool.zroot.datasets."qdrant" = {
      type = "zfs_fs";
      mountpoint = "/var/lib/qdrant";
      options = {
        compression = "lz4";
        recordsize = "128K"; # Good for sequential vector reads
        "com.sun:auto-snapshot" = "true";
      };
    };

    services.qdrant = {
      settings = {
        service = {
          # Reachability is restricted by the Naru interface firewall below.
          host = "::";
          http_port = httpPort;
          grpc_port = grpcPort;
          # Performance settings
          max_workers = 2; # Conservative for N100
          enable_cors = true;
        };

        storage = {
          storage_path = "/var/lib/qdrant/storage";
          snapshots_path = "/var/lib/qdrant/snapshots";
          # Performance: keep HNSW index on disk for memory efficiency
          on_disk_payload = true;
        };

        # HNSW index settings (memory efficient)
        hnsw_index = {
          on_disk = true;
        };

        # Disable telemetry
        telemetry_disabled = true;

        log_level = "INFO";
      };
    };

    # Resource limits for N100 + 32GB
    systemd.services.qdrant.serviceConfig = {
      MemoryMax = "6G";
      CPUQuota = "200%"; # 2 cores
    };

    # ZFS auto-creates the dataset root-owned; reset it to the service user.
    systemd.tmpfiles.rules = [
      "Z /var/lib/qdrant 0750 qdrant qdrant -"
    ];

    mulatta.reach = {
      qdrant-http = {
        port = httpPort;
        from = "mesh";
      };
      qdrant-grpc = {
        port = grpcPort;
        from = "mesh";
      };
    };
  };
}
