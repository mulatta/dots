{
  config,
  lib,
  pkgs,
  ...
}:
let
  gen = config.clan.core.vars.generators;
  naru = config.networking.naru;

  apiPort = 8094;
  relayPort = 9123;

  admitted =
    name:
    lib.concatMap (admit: admit.addresses) (
      lib.filter (admit: admit.port == config.mulatta.reach.${name}.port) config.mulatta.admits
    );

  onNaru =
    port:
    map
      (addr: {
        inherit addr port;
      })
      [
        naru.ipv4
        "[${naru.ipv6}]"
      ];
in
{
  services.msgvault = {
    enable = true;
    apiKeyFile = gen.msgvault.files.api-key.path;
    api = {
      listen = onNaru apiPort;
      allow = admitted "msgvault-api";
    };
    # msgvault has no OIDC; cask fronts it with oauth2-proxy.
    relay = {
      enable = true;
      origin = "https://msgvault.mulatta.io";
      listen = onNaru relayPort;
      allow = admitted "msgvault";
      authHeaderFile = gen.msgvault.files."nginx-auth.conf".path;
    };
  };

  clan.core.vars.generators.msgvault = import ../../../nixosModules/msgvault/api-key.nix {
    inherit pkgs;
    nginxOwner = "nginx";
  };

  mulatta.reach = {
    msgvault = {
      port = relayPort;
      from = [ "cask" ];
    };
    msgvault-api = {
      port = apiPort;
      from = [
        "rhesus"
        "malt"
        "psi"
      ];
    };
  };
}
