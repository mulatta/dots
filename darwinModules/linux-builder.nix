{ lib, ... }:
{
  nix.linux-builder = {
    enable = true;
    ephemeral = true;
    config.virtualisation = {
      cores = lib.mkForce 6;
      memorySize = lib.mkForce 6144;
      diskSize = lib.mkForce 61440;
    };
  };
}
