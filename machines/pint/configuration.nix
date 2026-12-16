{
  self,
  pkgs,
  lib,
  ...
}:
{
  imports = [
    self.inputs.srvos.nixosModules.common
    self.inputs.srvos.nixosModules.mixins-terminfo
    self.inputs.srvos.nixosModules.mixins-nix-experimental
    self.inputs.srvos.nixosModules.mixins-trusted-nix-caches
    self.inputs.harmonia.nixosModules.harmonia
    self.inputs.dure.nixosModules.naru
    self.inputs.dure.nixosModules.ca
    ../../nixosModules/dns-client.nix
    ../../nixosModules/firewall.nix
    ../../nixosModules/i18n.nix
    ../../nixosModules/journald.nix
    ../../nixosModules/minimal-docs.nix
    ../../nixosModules/naru.nix
    ../../nixosModules/nftables.nix
    ../../nixosModules/nix-daemon.nix
    ../../nixosModules/sctp.nix
    ../../nixosModules/users.nix
    self.inputs.nixos-hardware.nixosModules.raspberry-pi-5
    self.inputs.disko.nixosModules.disko
    ../../nixosModules/raspberry-pi
    # Radicle node transport leaks private repos until the next major release.
    # ../../nixosModules/radicle-mulatta.nix
    ./modules/disko-sd.nix
    ./modules/network.nix
  ];

  srvos.flake = { inherit (self) inputs; };
  srvos.registerSelf = false;
  clan.core.settings.state-version.enable = true;
  time.timeZone = lib.mkForce "Asia/Seoul";
  zramSwap.enable = lib.mkDefault true;
  security.sudo.execWheelOnly = lib.mkForce false;
  programs.nano.enable = false;

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "usbhid"
    "usb_storage"
    "uas"
    "vc4"
    "pcie_brcmstb"
    "reset-raspberrypi"
    "nvme"
  ];
  boot.kernelParams = [
    "console=tty1"
    "console=ttyAMA10,115200"
  ];

  # The RPi5 kernel (16K pages, VA_BITS=47) rejects vm.mmap_rnd_bits above 30 with EINVAL.
  boot.kernel.sysctl."vm.mmap_rnd_bits" = lib.mkForce 30;

  hardware.raspberry-pi = {
    boot.enable = true;
    config.all = {
      options = {
        arm_64bit = {
          enable = true;
          value = 1;
        };
        enable_uart = {
          enable = true;
          value = 1;
        };
        avoid_warnings = {
          enable = true;
          value = 1;
        };
        os_check = {
          enable = true;
          value = 0;
        };
        display_auto_detect = {
          enable = true;
          value = 1;
        };
        max_framebuffers = {
          enable = true;
          value = 2;
        };
      };
      dt-overlays.vc4-kms-v3d-pi5.enable = true;
    };
  };

  nixpkgs.pkgs = self.inputs.nixpkgs.legacyPackages.aarch64-linux;

  networking.hostName = "pint";

  services.openssh.enable = true;

  environment.systemPackages = with pkgs; [
    vim
    git
    btop
    libraspberrypi
    raspberrypi-eeprom
  ];

  programs.fish.enable = true;

  system.stateVersion = "25.05";
}
