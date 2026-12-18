{
  config,
  pkgs,
  ...
}:
let
  port = 8222;
in
{
  clan.core.vars.generators.vaultwarden = {
    files.admin-token = {
      secret = true;
      owner = "vaultwarden";
    };
    files.admin-token-plaintext.secret = true;

    runtimeInputs = with pkgs; [
      coreutils
      openssl
      libargon2
    ];

    script = ''
      PLAINTEXT=$(openssl rand 64 | openssl base64 -A | tr '+/' '-_' | tr -d '=')
      SALT=$(openssl rand -base64 16 | tr -d '\n')
      HASH=$(echo -n "$PLAINTEXT" | argon2 "$SALT" -id -t 3 -m 16 -p 4 -l 32 -e)
      echo "ADMIN_TOKEN='$HASH'" > "$out/admin-token"
      echo "$PLAINTEXT" > "$out/admin-token-plaintext"
    '';
  };

  clan.core.vars.generators.noa-vaultwarden = {
    share = true;
    files.master-password = {
      secret = true;
      deploy = false;
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      openssl rand -base64 32 | tr -d '\n' > "$out/master-password"
    '';
  };

  clan.core.vars.generators.vaultwarden-mail = {
    files.password = {
      secret = true;
      restartUnits = [ "kanidm-posix-passwords.service" ];
    };
    files.environment = {
      secret = true;
      restartUnits = [ "vaultwarden.service" ];
    };
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssl
    ];
    script = ''
      openssl rand -base64 32 | tr -d '\n' > "$out/password"
      {
        printf 'SMTP_PASSWORD='
        cat "$out/password"
        echo
      } > "$out/environment"
    '';
  };

  services.vaultwarden = {
    enable = true;
    dbBackend = "postgresql";
    environmentFile = [
      config.clan.core.vars.generators.vaultwarden.files.admin-token.path
      config.clan.core.vars.generators.vaultwarden-mail.files.environment.path
      config.clan.core.vars.generators.kanidm-vaultwarden-oidc.files.env.path
    ];
    config = {
      DATABASE_URL = "postgresql:///vaultwarden?host=/run/postgresql";
      DOMAIN = "https://vaultwarden.mulatta.io";
      SIGNUPS_ALLOWED = false;
      INVITATIONS_ALLOWED = false;
      SHOW_PASSWORD_HINT = false;
      ROCKET_ADDRESS = "127.0.0.1";
      ROCKET_PORT = port;
      IP_HEADER = "X-Real-IP";
      LOG_LEVEL = "warn";
      DATABASE_MAX_CONNS = 3;
      DATABASE_MIN_CONNS = 1;
      SMTP_HOST = "mail.mulatta.io";
      SMTP_PORT = 465;
      SMTP_SECURITY = "force_tls";
      SMTP_FROM = "vaultwarden@mulatta.io";
      SMTP_USERNAME = "vaultwarden_notify";
      _ENABLE_EMAIL_2FA = false;
      SSO_ENABLED = true;
      # noa logs in with its master password through rbw and has no Kanidm credential.
      SSO_ONLY = false;
      SSO_AUTHORITY = "${config.services.kanidm.server.settings.origin}/oauth2/openid/vaultwarden";
      SSO_CLIENT_ID = "vaultwarden";
      SSO_SIGNUPS_ALLOWED = false;
      # Kanidm drops an OAuth2 session once the login that issued it expires, after a day by default.
      SSO_AUTH_ONLY_NOT_SESSION = true;
    };
  };
  services.nginx.virtualHosts."vaultwarden.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    extraConfig = ''
      client_max_body_size 128M;
    '';
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      proxyWebsockets = true;
    };
    # The admin token alone should not face the internet.
    locations."/admin" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      extraConfig = ''
        allow 10.208.0.0/12;
        allow fdec:ca5f::/32;
        deny all;
      '';
    };
  };
}
