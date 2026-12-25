# From ZFS snapshots to a local repository and back.
{ pkgs, ... }:
{
  name = "rustic";

  nodes.machine = {
    imports = [
      ./options.nix
      ./config.nix
      ./zfs-snapshots.nix
    ];

    boot.supportedFilesystems = [ "zfs" ];
    networking.hostId = "deadbeef";

    virtualisation.emptyDiskImages = [ 1024 ];
    virtualisation.fileSystems =
      let
        dataset = device: {
          inherit device;
          fsType = "zfs";
          options = [ "noauto" ];
        };
      in
      {
        "/data" = dataset "tank/data";
        "/data/inner" = dataset "tank/data/inner";
      };

    systemd.tmpfiles.rules = [ "d /var/lib/rustic-repo 0700 rustic rustic - -" ];

    services.rustic = {
      enable = true;
      profiles.rustic.repository = {
        repository = "/var/lib/rustic-repo";
        password-file = "${pkgs.writeText "password" "test"}";
      };
      backups.system = {
        startAt = [ ];
        useProfiles = [ "rustic" ];
        sources = [
          "/data"
          "/data/inner"
        ];
        extraArgs = [
          "--glob"
          "!**/data/cache"
        ];
        useZfsSnapshots = true;
      };
    };
  };

  testScript = ''
    import json


    def backup():
        machine.succeed("systemctl start rustic-backup-files-system.service")
        assert "@" not in machine.succeed("zfs list -H -t snapshot -o name")


    machine.wait_for_unit("rustic-init.service")
    machine.succeed(
        "zpool create -O mountpoint=none tank /dev/vdb",
        "zfs create -o mountpoint=legacy tank/data",
        "zfs create -o mountpoint=legacy tank/data/inner",
        "mkdir -p /data && mount /data",
        "mkdir -p /data/inner && mount /data/inner",
        "echo top > /data/top.txt",
        "echo nested > /data/inner/nested.txt",
        "mkdir /data/cache && echo junk > /data/cache/junk.txt",
    )

    with subtest("a restore brings back every dataset without the excluded folder"):
        backup()
        machine.succeed("rm -r /data/top.txt /data/inner/nested.txt /data/cache")
        [group] = json.loads(machine.succeed("rustic snapshots --json"))
        [snapshot] = group["snapshots"]
        machine.succeed(f"NAME={snapshot['id']} FOLDERS=/data rustic-restore-system")
        machine.succeed("grep top /data/top.txt", "grep nested /data/inner/nested.txt")
        machine.fail("test -e /data/cache")

    with subtest("a snapshot left by an interrupted run does not block the next backup"):
        machine.succeed("zfs snapshot tank/data@rustic-system", "echo fresh > /data/top.txt")
        backup()
        machine.succeed("rustic dump latest:/data/top.txt | grep fresh")
  '';
}
