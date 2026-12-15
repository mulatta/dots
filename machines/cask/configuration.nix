{
  self,
  pkgs,
  lib,
  ...
}:
{
  imports = [
    self.nixosModules.default
    self.inputs.disko.nixosModules.disko
    self.inputs.srvos.nixosModules.server
    ../../nixosModules/auditd.nix
    ../../nixosModules/disko-vultr-zfs.nix
    ../../nixosModules/i18n.nix
    ../../nixosModules/journald.nix
    ../../nixosModules/kernel-hardening.nix
    ../../nixosModules/minimal-docs.nix
    ../../nixosModules/nix-daemon.nix
    ../../nixosModules/postgresql.nix
    ../../nixosModules/users.nix
    ../../nixosModules/vultr-vm.nix
    ./modules/atuin.nix
    ./modules/bulwark.nix
    ./modules/gitea
    ./modules/gitea-mq.nix
    ./modules/grafana
    ./modules/headscale.nix
    ./modules/kanidm
    ./modules/knot
    ./modules/network.nix
    ./modules/nginx
    ./modules/ntfy.nix
    ./modules/oauth2-proxy.nix
    ./modules/postgresql.nix
    ./modules/radicle.nix
    # Radicle node transport leaks private repos until the next major release.
    # ./modules/radicle-mirror.nix
    ./modules/sshd.nix
    ./modules/stalwart
    ./modules/step-ca.nix
    ./modules/uptermd
    ./modules/vaultwarden.nix
    ./modules/zhost.nix
  ];

  # cloud-init's DHCP-only network file would shadow the static addresses in network.nix.
  services.cloud-init.enable = false;

  # Uncapped ARC grew to most of the 8G VM and pushed services into swap.
  boot.kernelParams = [ "zfs.zfs_arc_max=3221225472" ];

  networking = {
    hostName = "cask";
    useDHCP = lib.mkDefault true;
    firewall.enable = true;
  };

  services = {
    openssh.enable = true;

    zfs.autoSnapshot = {
      frequent = 4;
      hourly = 4;
      daily = 2;
      weekly = 0;
      monthly = 0;
    };
  };

  services.journald.settings.Journal = {
    SystemMaxUse = lib.mkForce "8G";
    MaxRetentionSec = lib.mkForce "90day";
  };

  nixpkgs.pkgs = self.inputs.nixpkgs.legacyPackages.x86_64-linux;

  services.dbus.brokerPackage = self.packages.x86_64-linux.dbus-broker;

  environment.systemPackages = with pkgs; [
    btop
    git
    vim
  ];

  programs.fish.enable = true;

  system.stateVersion = "26.05";
}
