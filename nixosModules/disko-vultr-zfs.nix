{
  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    efiInstallAsRemovable = true;
  };

  disko.devices = {
    disk.system = {
      device = "/dev/vda";
      type = "disk";
      content = {
        type = "gpt";
        partitions = {
          boot = {
            type = "EF02";
            size = "1M";
          };
          ESP = {
            type = "EF00";
            size = "1G";
            content = {
              type = "filesystem";
              # udev re-reads the partition table after the last partition and briefly drops the links (nix-community/disko#739).
              preCreateHook = ''
                udevadm settle --timeout 120
                udevadm wait --settle --timeout 30 "$device"
              '';
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [
                "defaults"
                "umask=0077"
              ];
            };
          };
          zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "zroot";
            };
          };
        };
      };
    };

    zpool.zroot = {
      type = "zpool";
      rootFsOptions = {
        compression = "lz4";
        xattr = "sa";
        atime = "off";
        acltype = "posixacl";
        "com.sun:auto-snapshot" = "false";
      };
      options.ashift = "12";
      datasets = {
        "root".type = "zfs_fs";
        "root/nixos" = {
          type = "zfs_fs";
          mountpoint = "/";
          options."com.sun:auto-snapshot" = "true";
        };
        "root/nix" = {
          type = "zfs_fs";
          mountpoint = "/nix";
          options."com.sun:auto-snapshot" = "false";
        };
        "root/tmp" = {
          type = "zfs_fs";
          mountpoint = "/tmp";
          options.sync = "disabled";
        };
      };
    };
  };
}
