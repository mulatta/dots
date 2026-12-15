{
  self,
  config,
  lib,
  pkgs,
  ...
}:
let
  port = 3010;
  domain = "trek.mulatta.io";
  kanidmDomain = "idm.mulatta.io";
  stateDir = "/var/lib/trek";
  oidcEnv = "/run/trek-oidc.env";
  trek = self.packages.${pkgs.stdenv.hostPlatform.system}.trek.override { inherit stateDir; };
in
{
  clan.core.vars.generators.kanidm-trek-oidc = {
    share = true;
    files.secret = {
      secret = true;
      restartUnits = [ "trek.service" ];
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      openssl rand -hex 32 > "$out/secret"
    '';
  };

  systemd.services.trek = {
    description = "TREK travel planner";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = [ stateDir ];

    environment = {
      NODE_ENV = "production";
      HOST = "::";
      PORT = toString port;
      APP_URL = "https://${domain}";
      ALLOWED_ORIGINS = "https://${domain}";
      TRUST_PROXY = "1";
      XDG_CACHE_HOME = "%C/trek";
      TREK_SERVICES = "off";
      TREK_PLACES_ENABLED = "false";

      OIDC_ISSUER = "https://${kanidmDomain}/oauth2/openid/trek";
      OIDC_CLIENT_ID = "trek";
      OIDC_DISPLAY_NAME = "Kanidm";
      OIDC_ONLY = "true";
      # Kanidm's groups claim carries UUIDs and SPNs; groups_name carries plain names.
      OIDC_SCOPE = "openid email profile groups_name";
      OIDC_ADMIN_CLAIM = "groups";
      OIDC_ADMIN_VALUE = "admins";
    };

    serviceConfig = {
      ExecStart = lib.getExe trek;
      ExecStartPre = "+${pkgs.writeShellScript "trek-oidc-env" ''
        set -eu
        umask 077
        secret=$(< ${config.clan.core.vars.generators.kanidm-trek-oidc.files.secret.path})
        printf 'OIDC_CLIENT_SECRET=%s\n' "$secret" > ${oidcEnv}
      ''}";
      EnvironmentFile = "-${oidcEnv}";
      DynamicUser = true;
      StateDirectory = [
        "trek"
        "trek/data"
        "trek/uploads"
      ];
      StateDirectoryMode = "0750";
      CacheDirectory = "trek";
      Restart = "on-failure";

      CapabilityBoundingSet = "";
      LockPersonality = true;
      NoNewPrivileges = true;
      PrivateDevices = true;
      PrivateTmp = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHome = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectSystem = "strict";
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      SystemCallArchitectures = "native";
      UMask = "0027";
    };
  };

  mulatta.reach.trek = {
    inherit port;
    from = [ config.mulatta.gateway ];
  };
}
