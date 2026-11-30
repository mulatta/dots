{ self, lib, ... }:
{
  imports = [ self.inputs.srvos.nixosModules.hardware-vultr-vm ];

  # Vultr recovery uses noVNC; ttyS0 is unusable.
  srvos.boot.consoles = [ "tty0" ];
  boot.loader.grub.extraConfig = lib.mkForce "";

  # Firmware blobs serve no device on a VM.
  hardware.enableRedistributableFirmware = false;

  # Hyper-V module probing fails on Vultr.
  virtualisation.hypervGuest.enable = false;
}
