{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.networking) naru;
  port = 5752;
in
{
  clan.core.vars.generators.harmonia = {
    files.signing-key.restartUnits = [ "harmonia-dev.service" ];
    files.signing-key-pub.secret = false;
    runtimeInputs = [ pkgs.nix ];
    script = ''
      nix-store --generate-binary-cache-key cache.mulatta.io-1 "$out/signing-key" "$out/signing-key-pub"
    '';
  };

  services.harmonia-dev.cache = {
    enable = true;
    signKeyPaths = [ config.clan.core.vars.generators.harmonia.files.signing-key.path ];
    settings = {
      bind = "${naru.ipv4}:${toString port}";
      priority = 20;
    };
  };

  systemd.sockets.harmonia-dev.socketConfig = {
    ListenStream = lib.mkForce [
      "${naru.ipv4}:${toString port}"
      "[${naru.ipv6}]:${toString port}"
    ];
    FreeBind = true;
  };

  # nixbot roots only default-branch builds; pull request outputs stay for two weeks.
  services.harmonia-dev.gc.keepRecent = "14d";

  mulatta.reach.harmonia = {
    inherit port;
    from = [
      "cask"
      "malt"
      "pint"
      "psi"
      "rhesus"
      "taps"
    ];
  };
}
