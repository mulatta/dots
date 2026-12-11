{
  self,
  pkgs,
  ...
}:
{
  imports = [
    self.nixosModules.default
    self.inputs.disko.nixosModules.disko
    self.inputs.srvos.nixosModules.server
    ../../nixosModules/auditd.nix
    ../../nixosModules/disko-vultr-zfs.nix
    ../../nixosModules/kernel-hardening.nix
    ../../nixosModules/users.nix
    ../../nixosModules/vultr-vm.nix
  ];

  # Keep most of the 2G VM for the monitoring stack.
  boot.kernelParams = [ "zfs.zfs_arc_max=402653184" ];

  networking.hostName = "taps";

  nixpkgs.hostPlatform = "x86_64-linux";
  nixpkgs.config.allowUnfree = true;
  services.dbus.brokerPackage = self.packages.x86_64-linux.dbus-broker;

  environment.systemPackages = with pkgs; [
    btop
    git
    openldap
    vim
  ];

  programs.fish.enable = true;

  system.stateVersion = "25.05";
}
