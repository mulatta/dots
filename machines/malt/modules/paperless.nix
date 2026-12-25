{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  port = 28981;
  mcpPort = 28982;
  uiDomain = "paperless.mulatta.io";
  apiDomain = "paperless-api.mulatta.io";
  kanidmDomain = "idm.mulatta.io";
  oidcEnv = "/run/paperless-web-oidc.env";
in
{
  clan.core.vars.generators.kanidm-paperless-oidc = {
    share = true;
    files.secret = {
      secret = true;
      restartUnits = [ "paperless-web.service" ];
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      openssl rand -hex 32 > "$out/secret"
    '';
  };

  clan.core.vars.generators.paperless = {
    files.admin-password = {
      secret = true;
      owner = "paperless";
      group = "paperless";
    };
    files.secret-key = {
      secret = true;
      owner = "paperless";
      group = "paperless";
    };
    files.env = {
      secret = true;
      owner = "paperless";
      group = "paperless";
    };

    runtimeInputs = [ pkgs.openssl ];

    script = ''
      openssl rand -base64 32 | tr -d '\n' > "$out/admin-password"
      secret_key=$(openssl rand -base64 64 | tr -d '\n')
      echo -n "$secret_key" > "$out/secret-key"
      printf 'PAPERLESS_SECRET_KEY=%s\n' "$secret_key" > "$out/env"
    '';
  };

  services.paperless = {
    enable = true;
    dataDir = "/var/lib/paperless";
    mediaDir = "/var/lib/paperless/media";
    # Outside the Z rule below, whose chmod would mask the Nextcloud ACL.
    consumptionDir = "/srv/files/inbox";
    address = "::";
    inherit port;
    passwordFile = config.clan.core.vars.generators.paperless.files.admin-password.path;
    environmentFile = config.clan.core.vars.generators.paperless.files.env.path;
    database.createLocally = true;
    configureTika = true;
    # Wrappers build PYTHONPATH from passthru.dependencies; overrideAttrs keeps .override.
    package = pkgs.paperless-ngx.overrideAttrs (old: {
      passthru = old.passthru // {
        dependencies = old.passthru.dependencies ++ [
          self.packages.${pkgs.stdenv.hostPlatform.system}.paperless-rhwp
        ];
      };
      doCheck = false;
    });

    settings = {
      PAPERLESS_URL = "https://${uiDomain}";
      PAPERLESS_OCR_LANGUAGE = "kor+eng";
      # Tesseract otherwise splits Hangul syllables into separate words.
      PAPERLESS_OCR_USER_ARGS = builtins.toJSON {
        tesseract_config = [ "${pkgs.writeText "tesseract-hangul.cfg" "preserve_interword_spaces 1\n"}" ];
      };
      PAPERLESS_TIME_ZONE = "Asia/Seoul";
      PAPERLESS_ALLOWED_HOSTS = "${uiDomain},${apiDomain},localhost";
      PAPERLESS_CSRF_TRUSTED_ORIGINS = "https://${uiDomain},https://${apiDomain}";
      PAPERLESS_APPS = "allauth.socialaccount.providers.openid_connect";
      PAPERLESS_DISABLE_REGULAR_LOGIN = true;
      PAPERLESS_REDIRECT_LOGIN_TO_SSO = true;
      PAPERLESS_CONSUMER_RECURSIVE = true;
      PAPERLESS_CONSUMER_SUBDIRS_AS_TAGS = true;
      PAPERLESS_FILENAME_FORMAT = "{% if 'private' in tag_name_list %}private/{% endif %}{{ document_type }}/{{ created }} {{ correspondent }} {{ title }}";
    };
  };

  # Linkwarden owns port 3000; Paperless derives its endpoint from this port.
  services.gotenberg.port = 3002;

  systemd.tmpfiles.rules = [
    "Z /var/lib/paperless 0750 paperless paperless -"
    "C+ /var/lib/paperless/nixos-paperless-secret-key 0600 paperless paperless - ${config.clan.core.vars.generators.paperless.files.secret-key.path}"
    "a+ /srv/files/inbox - - - - u:nextcloud:rwx,d:u:nextcloud:rwx,d:u:paperless:rwx"
    "a+ /var/lib/paperless - - - - u:nextcloud:--x"
    "a+ /var/lib/paperless/media - - - - u:nextcloud:--x"
    "a+ /var/lib/paperless/media/documents - - - - u:nextcloud:--x"
    "A+ /var/lib/paperless/media/documents/originals - - - - u:nextcloud:r-X,d:u:nextcloud:r-X"
  ];

  # The stored env still carries PAPERLESS_SOCIALACCOUNT_PROVIDERS; this later file wins.
  systemd.services.paperless-web.serviceConfig = {
    ExecStartPre = [
      "+${pkgs.writeShellScript "paperless-oidc-env" ''
        set -eu
        umask 077
        providers=$(${lib.getExe pkgs.jq} -cn \
          --rawfile secret ${config.clan.core.vars.generators.kanidm-paperless-oidc.files.secret.path} \
          --arg server_url "https://${kanidmDomain}/oauth2/openid/paperless" \
          '{openid_connect:{OAUTH_PKCE_ENABLED:true,APPS:[{provider_id:"kanidm",name:"Kanidm",client_id:"paperless",secret:($secret | rtrimstr("\n")),settings:{server_url:$server_url,oauth_pkce_enabled:true,fetch_userinfo:true,token_auth_method:"client_secret_basic",uid_field:"sub"}}]}}')
        printf "PAPERLESS_SOCIALACCOUNT_PROVIDERS='%s'\n" "$providers" > ${oidcEnv}
      ''}"
    ];
    EnvironmentFile = lib.mkAfter [ "-${oidcEnv}" ];
  };

  systemd.services.paperless-scheduler = {
    after = [ "postgresql.service" ];
    requires = [ "postgresql.service" ];
  };

  mulatta.reach.paperless = {
    inherit port;
    from = [ config.mulatta.gateway ];
  };

  mulatta.reach.paperless-mcp = {
    port = mcpPort;
    from = [ "citra" ];
  };

  clan.core.vars.generators.paperless-mcp = {
    files.env = {
      secret = true;
      restartUnits = [ "paperless-mcp.service" ];
    };
    prompts.api-token = {
      description = "API token of a Paperless user limited to what agents may do; MCP callers get all of that user's permissions";
      type = "hidden";
    };
    script = ''
      printf 'PAPERLESS_API_TOKEN=%s\n' "$(cat "$prompts/api-token")" > "$out/env"
    '';
  };

  systemd.services.paperless-mcp = {
    description = "Paperless MCP server";
    wantedBy = [ "multi-user.target" ];
    after = [ "paperless-web.service" ];
    environment = {
      PAPERLESS_BASE_URL = "http://localhost:${toString port}";
      MCP_PORT = toString mcpPort;
      DOTNET_hostBuilder__reloadConfigOnChange = "false";
    };
    serviceConfig = {
      ExecStart = lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.paperless-mcp;
      EnvironmentFile = config.clan.core.vars.generators.paperless-mcp.files.env.path;
      DynamicUser = true;
      Restart = "on-failure";
    };
  };
}
