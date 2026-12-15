{ pkgs, ... }:
{
  # Nothing here uses SCTP, and it is the nginx2root local root path.
  boot.extraModprobeConfig = ''
    install sctp ${pkgs.coreutils}/bin/false
  '';
}
