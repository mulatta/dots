{
  config,
  lib,
  ...
}:
{
  programs.ssh.extraConfig = ''
    Host *.x
      StrictHostKeyChecking accept-new
  '';

  services.openssh.openFirewall = lib.mkIf (
    config.networking.hostName != config.mulatta.gateway
  ) false;
  mulatta.reach = lib.mkIf (config.networking.hostName != config.mulatta.gateway) (
    lib.listToAttrs (
      map (
        port:
        lib.nameValuePair "ssh-${toString port}" {
          inherit port;
          via = [
            "tinc.naru"
            "wireguard"
          ];
          from = [
            "rhesus"
            "citra"
          ];
        }
      ) config.services.openssh.ports
    )
  );
}
