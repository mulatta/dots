{
  config,
  lib,
  ...
}:
{
  programs.ssh.extraConfig = ''
    # Use certificate-based authentication for mesh networks
    Host *.x
      StrictHostKeyChecking accept-new
  '';

  # Cask shares public SSH with Gitea and keeps its bootstrap path until
  # out-of-band recovery is verified. Ordinary hosts need no public SSH.
  services.openssh.openFirewall = lib.mkIf (config.networking.hostName != "cask") false;
  mulatta.reach = lib.mkIf (config.networking.hostName != "cask") (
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
