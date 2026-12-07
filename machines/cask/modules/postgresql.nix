{ config, ... }:
let
  dumps = config.services.postgresqlBackup.location;
in
{
  # Each nightly dump rewrites every byte, so local snapshots would keep a full copy per day.
  disko.devices.zpool.zroot.datasets."root/postgresql-dumps" = {
    type = "zfs_fs";
    mountpoint = dumps;
    options."com.sun:auto-snapshot" = "false";
  };
  clan.core.state.postgresql-dumps.folders = [ dumps ];

  services.postgresql = {
    settings = {
      shared_buffers = "64MB";
      effective_cache_size = "1GB";
    };
    ensureDatabases = [
      "stalwart-mail"
      "vaultwarden"
      "step-ca"
    ];
    ensureUsers = [
      {
        name = "stalwart-mail";
        ensureDBOwnership = true;
      }
      {
        name = "vaultwarden";
        ensureDBOwnership = true;
      }
      {
        name = "step-ca";
        ensureDBOwnership = true;
      }
    ];
  };
}
