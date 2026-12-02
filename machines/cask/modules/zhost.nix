{
  self,
  config,
  pkgs,
  ...
}:
let
  domain = "zotero.mulatta.io";
  # zhost's internal listen address (kept off the public interface; nginx fronts it).
  addr = "127.0.0.1:8189";
  zhostUpstream = "http://${addr}";
in
{
  imports = [ self.inputs.zhost.nixosModules.zhost ];

  # zhost's nixosModule defaults services.zhost.package to pkgs.zhost, provided
  # by the flake's overlay (which also re-points zotero and adds rustfs; both
  # harmless on a server).
  nixpkgs.overlays = [ self.inputs.zhost.overlays.default ];

  # Secrets: the API key is minted here (openssl); the R2 credentials are an
  # external capability (a bucket-scoped R2 API token created in the Cloudflare
  # dashboard) supplied once at deploy via hidden prompts and persisted.
  clan.core.vars.generators.zhost = {
    files.api-key = {
      secret = true;
      owner = config.services.zhost.user;
    };
    files.r2-access-key = {
      secret = true;
      owner = config.services.zhost.user;
    };
    files.r2-secret-key = {
      secret = true;
      owner = config.services.zhost.user;
    };

    prompts.r2-access-key = {
      description = "zhost R2 Access Key ID (zotero bucket)";
      type = "hidden";
      persist = true;
    };
    prompts.r2-secret-key = {
      description = "zhost R2 Secret Access Key (zotero bucket)";
      type = "hidden";
      persist = true;
    };

    runtimeInputs = with pkgs; [
      coreutils
      openssl
    ];

    script = ''
      openssl rand -hex 32 > "$out/api-key"
      cat "$prompts/r2-access-key" > "$out/r2-access-key"
      cat "$prompts/r2-secret-key" > "$out/r2-secret-key"
    '';
  };

  services.zhost = {
    enable = true;
    bind = addr;
    publicUrl = "https://${domain}";
    # Local PostgreSQL over the peer socket; createLocalDatabase (default true)
    # provisions the zhost database and role on cask's postgres.
    loginAuthorizedUser = "seungwon@mulatta.io";

    apiKeyFile = config.clan.core.vars.generators.zhost.files.api-key.path;

    s3 = {
      endpoint = "https://a36871be6860124304dfb5c3b3eb8c1a.r2.cloudflarestorage.com";
      region = "auto";
      bucket = "zotero";
      pathStyle = true;
      presignTtl = 300;
      accessKeyFile = config.clan.core.vars.generators.zhost.files.r2-access-key.path;
      secretKeyFile = config.clan.core.vars.generators.zhost.files.r2-secret-key.path;
    };
  };

  # zhost is public for sync; only enrollment at /login needs a Kanidm identity.
  mulatta.oauth2Proxy.zhost = {
    description = "OAuth2 Proxy for zhost enrollment (/login)";
    inherit domain;
    upstream = zhostUpstream;
    port = 4182;
    cookieExpire = "72h";
    paths = [ "/login" ];
    extraArgs = [
      "--set-xauthrequest=true"
      "--pass-access-token=true"
      "--pass-authorization-header=true"
      "--set-authorization-header=true"
    ];
  };

  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    mulatta.securityHeaders = "deny";
    locations = {
      "/" = {
        proxyPass = zhostUpstream;
        proxyWebsockets = true;
        extraConfig = ''
          client_max_body_size 512M;
          proxy_request_buffering off;
          proxy_read_timeout 3600s;
          proxy_send_timeout 3600s;
        '';
      };
    };
  };
}
