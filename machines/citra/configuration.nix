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
    ./modules/asterisk
    ./modules/disko.nix
    ./modules/harmonia.nix
    ./modules/hermes
    ./modules/hindsight.nix
    ./modules/initrd.nix
    ./modules/nixbot.nix
    ./modules/tribuchet.nix
    ./modules/network.nix
    ./modules/neko
    ./modules/rustfs.nix
    ../../nixosModules/gnome-desktop.nix
    ./modules/searxng.nix
    ./modules/ovis.nix
    ./modules/dev-ports.nix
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

  services.smartd.enable = true;

  # The NCT6687 Super I/O has no mainline driver, so fan RPM and PWM need nct6687d.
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
