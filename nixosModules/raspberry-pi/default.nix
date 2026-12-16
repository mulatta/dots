{
  imports = [
    ./config.nix
    ./boot.nix
  ];

  # No Raspberry Pi has a TPM; nixos-hardware turns this off only for the Pi 4.
  boot.initrd.systemd.tpm2.enable = false;
}
