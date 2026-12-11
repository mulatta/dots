{
  self,
  config,
  pkgs,
  ...
}:
{
  imports = [
    self.nixosModules.default
    self.inputs.srvos.nixosModules.server
    self.inputs.disko.nixosModules.disko
    self.inputs.flakelet.nixosModules.flakelet
    ../../nixosModules/postgresql.nix
    ./modules/agentsview.nix
    ./modules/disko.nix
    ./modules/hermes
    ./modules/hindsight.nix
    ./modules/msgvault.nix
    ./modules/initrd.nix
    ./modules/nixbot.nix
    ./modules/tribuchet.nix
    ./modules/network.nix
    ./modules/neko
    ./modules/rustfs.nix
    ../../nixosModules/gnome-desktop.nix
    ./modules/searxng.nix
    ./modules/ovis.nix
    ./modules/mcp-servers/youtube.nix
  ];

  networking.hostName = "citra";
  nixpkgs.pkgs = self.inputs.nixpkgs.legacyPackages.x86_64-linux;
  services.dbus.brokerPackage = self.packages.x86_64-linux.dbus-broker;

  environment.systemPackages = with pkgs; [
    vim
    btop
  ];
  programs.fish.enable = true;

  # SMART health and temperature alerts for the two mirrored SSDs.
  services.smartd.enable = true;

  # The Nuvoton NCT6687 Super I/O has no mainline driver; without it the
  # CPU cooler fans have no RPM or PWM readout. Monitoring only: fan curves
  # stay in the BIOS.
  boot.extraModulePackages = [ config.boot.kernelPackages.nct6687d ];
  boot.kernelModules = [ "nct6687" ];

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
  };

  system.stateVersion = "26.05";
}
