{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  envOf = name: config.clan.core.vars.generators."oauth2-proxy-${name}".files.env.path;
  kanidm = config.services.kanidm;
in
{
  # services.oauth2-proxy runs one instance, so each instance here is its own unit.
  options.mulatta.oauth2Proxy = mkOption {
    default = { };
    description = "oauth2-proxy instances that put a vhost behind a Kanidm login. The name is the Kanidm OAuth2 client.";
    type = types.attrsOf (
      types.submodule {
        options = {
          description = mkOption {
            type = types.str;
            description = "Description of the systemd unit.";
          };
          domain = mkOption {
            type = types.str;
            description = "Name of the vhost the proxy fronts.";
          };
          upstream = mkOption {
            type = types.str;
            description = "URL the proxy forwards a logged-in request to.";
          };
          port = mkOption {
            type = types.port;
            description = "Loopback port the proxy listens on.";
          };
          cookieExpire = mkOption {
            type = types.str;
            example = "12h";
            description = "Lifetime of the session cookie.";
          };
          paths = mkOption {
            type = types.nonEmptyListOf types.str;
            default = [ "/" ];
            description = "Locations of the vhost that pass through the proxy. Without `/`, the proxy's own `/oauth2/` location is added.";
          };
          extraArgs = mkOption {
            type = types.listOf types.str;
            default = [ ];
            description = "More oauth2-proxy flags.";
          };
        };
      }
    );
  };

  config = {
    mulatta.upstreams = lib.concatMap (
      {
        domain,
        paths,
        upstream,
        ...
      }:
      map (location: {
        vhost = domain;
        inherit location;
        url = upstream;
      }) paths
    ) (lib.attrValues config.mulatta.oauth2Proxy);

    assertions = lib.mapAttrsToList (
      name: proxy:
      let
        client = kanidm.provision.systems.oauth2.${name} or null;
        callback = "https://${proxy.domain}/oauth2/callback";
      in
      {
        assertion = client != null && client.public && lib.elem callback (lib.toList client.originUrl);
        message = "mulatta.oauth2Proxy.${name} needs a public Kanidm OAuth2 client named ${name} whose originUrl has ${callback}.";
      }
    ) config.mulatta.oauth2Proxy;

    users.groups.oauth2-proxy = { };
    users.users.oauth2-proxy = {
      isSystemUser = true;
      group = "oauth2-proxy";
    };

    clan.core.vars.generators = lib.mapAttrs' (
      name: _:
      lib.nameValuePair "oauth2-proxy-${name}" {
        files.env = {
          secret = true;
          owner = "oauth2-proxy";
        };
        runtimeInputs = [ pkgs.openssl ];
        # Public PKCE client: the client secret is an unused placeholder.
        script = ''
          COOKIE_SECRET=$(openssl rand -hex 16)
          cat > "$out/env" <<EOF
          OAUTH2_PROXY_COOKIE_SECRET=$COOKIE_SECRET
          OAUTH2_PROXY_CLIENT_SECRET=unused-public-client
          EOF
        '';
      }
    ) config.mulatta.oauth2Proxy;

    systemd.services = lib.mapAttrs' (
      name: proxy:
      let
        args = [
          "--provider=oidc"
          "--client-id=${name}"
          "--oidc-issuer-url=${kanidm.server.settings.origin}/oauth2/openid/${name}"
          "--redirect-url=https://${proxy.domain}/oauth2/callback"
          "--scope=openid email profile"
          "--email-domain=mulatta.io"
          "--code-challenge-method=S256"
          "--insecure-oidc-allow-unverified-email=true"
        ]
        ++ proxy.extraArgs
        ++ [
          "--reverse-proxy=true"
          "--request-logging=false"
          "--skip-provider-button=true"
          "--cookie-domain=${proxy.domain}"
          "--cookie-name=_oauth2_proxy_${name}"
          "--cookie-secure=true"
          "--cookie-httponly=true"
          "--cookie-refresh=1h"
          "--cookie-expire=${proxy.cookieExpire}"
          "--upstream=${proxy.upstream}"
          "--http-address=127.0.0.1:${toString proxy.port}"
        ];
      in
      lib.nameValuePair "oauth2-proxy-${name}" {
        inherit (proxy) description;
        wantedBy = [ "multi-user.target" ];
        wants = [
          "kanidm.service"
          "network-online.target"
        ];
        after = [
          "kanidm.service"
          "network-online.target"
        ];
        restartTriggers = [ (envOf name) ];
        serviceConfig = {
          User = "oauth2-proxy";
          Group = "oauth2-proxy";
          EnvironmentFile = envOf name;
          ExecStart = "${lib.getExe config.services.oauth2-proxy.package} ${lib.escapeShellArgs args}";
          Restart = "always";
          # Kanidm is not ready at boot; spaced retries stay under the start limit.
          RestartSec = 5;
        };
      }
    ) config.mulatta.oauth2Proxy;

    services.nginx.virtualHosts = lib.mkMerge (
      lib.mapAttrsToList (
        _: proxy:
        let
          target = "http://127.0.0.1:${toString proxy.port}";
        in
        {
          ${proxy.domain}.locations = lib.mkMerge [
            (lib.genAttrs proxy.paths (_: {
              proxyPass = target;
              proxyWebsockets = true;
            }))
            (lib.mkIf (!lib.elem "/" proxy.paths) { "/oauth2/".proxyPass = target; })
          ];
        }
      ) config.mulatta.oauth2Proxy
    );
  };
}
