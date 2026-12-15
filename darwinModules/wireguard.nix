{
  config,
  lib,
  pkgs,
  ...
}:
let
  secretPath = config.clan.core.vars.generators.wireguard-keys-wireguard.files.privatekey.path;

  sbeeAdminAddress = "10.100.0.200/32";
  etaWgAdmin = {
    publicKey = "3fJoR3zVE9zpfKEXqvavLksOlWeFxqZd3f2fFUOkW1Y=";
    endpoint = "141.164.53.203:51820";
    allowedIPs = [ "10.100.0.1/32" ];
    persistentKeepalive = 25;
  };

  wgQuickWrapper = pkgs.writeShellScript "wg-quick-wireguard-start" ''
    runtimeConfig=/var/run/wireguard-config/wireguard.conf
    /bin/wait4path "${secretPath}"
    /bin/mkdir -p "$(/usr/bin/dirname "$runtimeConfig")"
    /bin/cp /etc/wireguard/wireguard.conf "$runtimeConfig"
    /bin/chmod 600 "$runtimeConfig"
    ${pkgs.wireguard-tools}/bin/wg-quick down "$runtimeConfig" 2>/dev/null || true
    # AbandonProcessGroup keeps old route monitors alive, managing routes for a dead utun.
    pkill -f 'wireguard-go utun' 2>/dev/null || true
    pkill -f 'route -n monitor' 2>/dev/null || true
    rm -rf /var/run/wireguard 2>/dev/null || true
    ${pkgs.wireguard-tools}/bin/wg-quick up "$runtimeConfig"
  '';
in
{
  networking.wg-quick.interfaces.wireguard.address = lib.mkAfter [ sbeeAdminAddress ];
  networking.wg-quick.interfaces.wireguard.peers = lib.mkAfter [ etaWgAdmin ];

  # nix-darwin's wg-quick autostart races the sops secret, and clan-core's module may enable it.
  networking.wg-quick.interfaces.wireguard.autostart = lib.mkForce false;

  launchd.daemons.wg-quick-wireguard.serviceConfig = {
    ProgramArguments = [
      "/bin/sh"
      "-c"
      "/bin/wait4path /nix/store && exec ${wgQuickWrapper}"
    ];
    EnvironmentVariables.PATH = lib.concatStringsSep ":" [
      "${pkgs.wireguard-tools}/bin"
      "${pkgs.wireguard-go}/bin"
      "${pkgs.coreutils}/bin"
      "${pkgs.gnugrep}/bin"
      "${pkgs.iproute2mac}/bin"
      "/usr/bin"
      "/usr/sbin"
      "/bin"
      "/sbin"
    ];
    RunAtLoad = true;
    # wg-quick forks wireguard-go as a daemon; let it survive after wrapper exits
    AbandonProcessGroup = true;
    StandardOutPath = "/var/log/wg-quick-wireguard.log";
    StandardErrorPath = "/var/log/wg-quick-wireguard.log";
  };
}
