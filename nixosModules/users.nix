{ ... }:
let
  seungwonKey = [
    "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBAbiIX1IpgsaylNgtDb04IM4jQKlU+RVwDr8YGfXLwuHWn3xydzTYeg3o/T9UX/j2326D7tnL7kMq7XvmhuSd8Y= ssh@secretive.rhesus.local"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILsNxLymPlu3+FJmn1/uBATTN8xgJ2UJQi7VddQJfif6 seungwon@citra"
  ];

in
{
  programs.zsh.enable = true;
  users.users.seungwon = {
    home = "/home/seungwon";
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
    shell = "/run/current-system/sw/bin/zsh";
    openssh.authorizedKeys.keys = seungwonKey;
  };

  users.users.root = {
    shell = "/run/current-system/sw/bin/bash";
    openssh.authorizedKeys.keys = seungwonKey;
  };

  security.sudo.wheelNeedsPassword = false;
}
