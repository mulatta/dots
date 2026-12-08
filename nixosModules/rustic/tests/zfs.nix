{ pkgs }:

pkgs.testers.runNixOSTest {
  name = "rustic-zfs";

  nodes.machine = {
    imports = [
      ../options.nix
      ../config.nix
      ../zfs-snapshots.nix
    ];

    boot.supportedFilesystems = [ "zfs" ];
    networking.hostId = "deadbeef";

    virtualisation.emptyDiskImages = [ 1024 ];
    virtualisation.fileSystems =
      let
        dataset = device: {
          inherit device;
          fsType = "zfs";
          options = [
            "noauto"
            "nofail"
          ];
        };
      in
      {
        "/data" = dataset "tank/data";
        "/data/inner" = dataset "tank/data/inner";
        "/other" = dataset "tank/other";
      };

    systemd.tmpfiles.rules = [ "d /var/lib/rustic-repo 0700 rustic rustic - -" ];

    services.rustic = {
      enable = true;
      profiles.rustic.repository = {
        repository = "/var/lib/rustic-repo";
        password-file = "${pkgs.writeText "rustic-test-password" "test"}";
      };
      backups.system = {
        startAt = [ ];
        useProfiles = [ "rustic" ];
        sources = [
          "/data"
          "/data/inner"
          "/other"
        ];
        extraArgs = [
          "--glob"
          "!**/other/cache"
        ];
        useZfsSnapshots = true;
      };
    };
  };

  testScript = ''
    import json

    kept = {
        "/data/top.txt": "top",
        "/data/inner/nested.txt": "nested",
        "/other/side.txt": "side",
        "/data/sub/deep.txt": "deep",
    }
    excluded = "/other/cache/junk.txt"

    def backup_paths():
        listing = machine.succeed("rustic ls latest").splitlines()
        return {"/" + line for line in listing}

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("rustic-init.service")

    machine.succeed(
        "zpool create -O mountpoint=none tank /dev/vdb",
        "zfs create -o mountpoint=legacy tank/data",
        "zfs create -o mountpoint=legacy tank/data/inner",
        "zfs create -o mountpoint=legacy tank/other",
        "mkdir -p /data /other",
        "mount /data",
        "mkdir -p /data/inner",
        "mount /data/inner",
        "mount /other",
        "mkdir -p /data/sub",
        "mkdir -p /other/cache",
        f"echo junk > {excluded}",
    )
    for path, content in kept.items():
        machine.succeed(f"echo {content} > {path}")

    with subtest("the backup holds every source at its own path"):
        machine.succeed("systemctl start rustic-backup-files-system.service")
        paths = backup_paths()
        for path in kept:
            assert path in paths, f"{path} is missing from the backup: {sorted(paths)}"
        assert not any("rustic-zfs" in p for p in paths), f"staging paths leaked: {sorted(paths)}"

    with subtest("the excluded directory stays out of the backup"):
        assert excluded not in backup_paths()

    with subtest("the backup leaves no snapshot behind"):
        snapshots = machine.succeed("zfs list -H -t snapshot -o name")
        assert "@rustic-system" not in snapshots, snapshots

    machine.succeed("find /data /other -type f -delete")
    machine.succeed("test -z \"$(find /data /other -type f)\"")

    snapshot = [
        s["id"]
        for group in json.loads(machine.succeed("rustic snapshots --json"))
        for s in group["snapshots"]
    ][-1]

    with subtest("restore refuses a folder the backup does not hold"):
        machine.fail(f"NAME={snapshot} FOLDERS=/data/sub rustic-restore-system")
        machine.fail("test -e /data/sub/deep.txt")

    with subtest("restore brings back every source, nested dataset included"):
        machine.succeed(f"NAME={snapshot} FOLDERS=/data:/other rustic-restore-system")
        for path, content in kept.items():
            restored = machine.succeed(f"cat {path}").strip()
            assert restored == content, f"{path}: {restored!r} != {content!r}"
        machine.fail(f"test -e {excluded}")

    with subtest("a snapshot left by an interrupted run does not block the next backup"):
        machine.succeed("zfs snapshot tank/data@rustic-system")
        machine.succeed("echo fresh > /data/top.txt")
        machine.succeed("systemctl start rustic-backup-files-system.service")
        assert "@rustic-system" not in machine.succeed("zfs list -H -t snapshot -o name")
        backed_up = machine.succeed("rustic dump latest:/data/top.txt").strip()
        assert backed_up == "fresh", f"the backup read the stale snapshot: {backed_up!r}"
  '';
}
