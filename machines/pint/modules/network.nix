{ pkgs, ... }:
{
  hardware.facter.detected.dhcp.interfaces = [ "end0" ];

  networking.useDHCP = false;

  environment.systemPackages = [ pkgs.iw ];
}
