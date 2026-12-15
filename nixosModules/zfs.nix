{
  config,
  lib,
  pkgs,
  self,
  ...
}:
{
  imports = [ self.inputs.srvos.nixosModules.mixins-latest-zfs-kernel ];

  config = lib.mkIf config.boot.zfs.enabled {
    environment.systemPackages = [
      pkgs.zfs-prune-snapshots
    ];

    boot.zfs.package = pkgs.zfs_unstable;

    # Only this machine imports its pools, so a rescue boot's hostId drift must not block boot.
    boot.zfs.forceImportRoot = true;

    services.zfs.autoSnapshot.enable = true;
  };
}
