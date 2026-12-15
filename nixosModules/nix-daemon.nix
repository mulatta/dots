{
  lib,
  pkgs,
  config,
  self,
  ...
}:
let
  asGB = size: toString (size * 1024 * 1024 * 1024);
  citra = self.nixosConfigurations.citra.config;
  harmonia = "http://citra.n:${toString citra.mulatta.reach.harmonia.port}";
  inherit (lib) mkDefault mkForce;
in
{
  services.harmonia-dev.gc = {
    enable = mkDefault true;
    automatic = mkDefault true;
    dates = mkDefault "03:15";
    deleteOlderThan = mkDefault "14d";
  };

  nix = {
    gc.automatic = mkForce false;
    # auto-optimise-store already deduplicates on write.
    optimise.automatic = mkForce false;

    nixPath = [ "nixpkgs=${self.inputs.nixpkgs}" ];

    settings = {
      substituters = [
        "https://cache.nixos.org"
        "https://nix-community.cachix.org"
      ]
      ++ lib.optional (config.networking.hostName != "citra") harmonia;

      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "cache.mulatta.io-1:WKLhzuAB8FIbSVOPa0xQfnKvYiyWMQdsoH9tRZXRZZg="
      ];

      system-features = [
        "benchmark"
        "big-parallel"
        "ca-derivations"
        "kvm"
        "nixos-test"
        "recursive-nix"
        "uid-range"
      ];

      min-free = asGB 10;
      max-free = asGB 50;

      auto-optimise-store = true;

      # nix-direnv relies on kept outputs and derivations to protect its shells from gc.
      keep-outputs = true;
      keep-derivations = true;

      trusted-users = [
        "@wheel"
        "root"
      ];

      warn-dirty = false;

      # ZFS keeps metadata consistent without Nix's fsync.
      fsync-metadata = lib.mkIf (config.fileSystems."/".fsType == "zfs") false;
    };
  };

  systemd.timers.nix-cleanup-gcroots = {
    timerConfig = {
      OnCalendar = [ "weekly" ];
      Persistent = true;
    };
    wantedBy = [ "timers.target" ];
  };

  systemd.services.nix-cleanup-gcroots = {
    serviceConfig = {
      Type = "oneshot";
      ExecStart = [
        "${pkgs.findutils}/bin/find /nix/var/nix/gcroots/auto /nix/var/nix/gcroots/per-user -type l -mtime +14 -delete"
        "${pkgs.findutils}/bin/find /nix/var/nix/temproots -type f -mtime +10 -delete"
        "${pkgs.findutils}/bin/find /nix/var/nix/gcroots -xtype l -delete"
      ];
    };
  };
}
