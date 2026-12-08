{ config, lib, ... }:
let
  nginx = config.services.nginx;
  nginxStatements = lib.splitString ";" (
    lib.concatStringsSep "\n" (
      [
        nginx.httpConfig
        nginx.commonHttpConfig
        nginx.appendHttpConfig
      ]
      ++ lib.concatMap (
        v: [ v.extraConfig ] ++ map (l: l.extraConfig) (builtins.attrValues v.locations)
      ) (builtins.attrValues nginx.virtualHosts)
    )
  );
  logsQuery =
    s:
    builtins.match ".*log_format[[:space:]].*\\$(request|request_uri|args|query_string|arg_[a-z_]+|http_referer)([^a-z_].*)?" s
    != null;
  logsCombined =
    s:
    let
      m = builtins.match "(.*[[:space:]{])?access_log[[:space:]]+([^[:space:]]+)[[:space:]]*" s;
    in
    m != null && lib.last m != "off";

  naruOnly = ''
    allow 10.208.0.0/12;
    allow fdec:ca5f::/32;
    deny all;
  '';

  securityHeaders = frameOptions: ''
    add_header X-Frame-Options "${frameOptions}" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
  '';

  upstream = lib.types.submodule (
    { config, ... }:
    let
      found = builtins.match "([a-z]+)://([^]/:?$[]+|\\[[^]]+])(:([0-9]+))?([/?$].*)?" config.url;
    in
    {
      options = {
        vhost = lib.mkOption { type = lib.types.str; };
        location = lib.mkOption { type = lib.types.str; };
        url = lib.mkOption { type = lib.types.str; };
        host = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          readOnly = true;
          default = if found == null then null else lib.toLower (lib.removeSuffix "." (lib.elemAt found 1));
        };
        port = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          readOnly = true;
          default =
            if found == null then
              null
            else if lib.elemAt found 3 != null then
              lib.elemAt found 3
            else if lib.elemAt found 0 == "https" then
              "443"
            else
              "80";
        };
      };
    }
  );

  loopback = lib.filter (
    { host, ... }:
    lib.elem host [
      "localhost"
      "127.0.0.1"
      "[::1]"
    ]
  ) config.mulatta.upstreams;
  viaLocalhost = lib.filter ({ host, ... }: host == "localhost") loopback;
  shared = lib.filterAttrs (_: hosts: lib.length hosts > 1) (
    lib.mapAttrs (_: ups: lib.unique (map ({ host, ... }: host) ups)) (
      lib.groupBy ({ port, ... }: port) loopback
    )
  );
  forwards = s: builtins.match "(.*[{}\n])?[[:space:]]*(proxy_pass|upstream)[[:space:]].*" s != null;
  fallbacks = lib.filter (name: nginx.virtualHosts.${name}.acmeFallbackHost != null) (
    builtins.attrNames nginx.virtualHosts
  );
in
{
  options.mulatta.upstreams = lib.mkOption {
    type = lib.types.listOf upstream;
    default = [ ];
    description = "Where nginx locations and the proxies in front of them forward requests.";
  };

  options.services.nginx.virtualHosts = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        let
          serverName = if config.serverName != null then config.serverName else name;
          serverNames = [ serverName ] ++ config.serverAliases;
          naruHost = lib.all (lib.hasSuffix ".n") serverNames;
        in
        {
          options.mulatta.securityHeaders = lib.mkOption {
            type = lib.types.nullOr (
              lib.types.enum [
                "deny"
                "sameorigin"
              ]
            );
            default = null;
            description = "Opt-in response security-header policy.";
          };

          config.extraConfig = lib.mkMerge [
            (lib.mkIf (config.mulatta.securityHeaders != null) (
              lib.mkBefore (
                securityHeaders
                  {
                    deny = "DENY";
                    sameorigin = "SAMEORIGIN";
                  }
                  .${config.mulatta.securityHeaders}
              )
            ))

            (lib.mkIf naruHost (lib.mkAfter naruOnly))
          ];
        }
      )
    );
  };

  config = lib.mkIf nginx.enable {
    mulatta.upstreams = lib.concatLists (
      lib.mapAttrsToList (
        vhost:
        { locations, ... }:
        lib.concatLists (
          lib.mapAttrsToList (
            location:
            { proxyPass, ... }:
            lib.optional (proxyPass != null) {
              inherit vhost location;
              url = proxyPass;
            }
          ) locations
        )
      ) nginx.virtualHosts
    );

    assertions = [
      {
        assertion = viaLocalhost == [ ];
        message = "${
          lib.concatMapStringsSep ", " ({ vhost, location, ... }: "${vhost} ${location}") viaLocalhost
        } proxy to localhost, which nginx resolves to both 127.0.0.1 and ::1. Name the address the service listens on.";
      }
      {
        assertion = shared == { };
        message = "loopback ports ${
          lib.concatStringsSep ", " (
            lib.mapAttrsToList (port: hosts: "${port} (${lib.concatStringsSep ", " hosts})") shared
          )
        } are proxied at more than one address, so two services may share the port.";
      }
      {
        assertion = nginx.upstreams == { };
        message = "services.nginx.upstreams forwards requests the upstream checks do not read. Use the location's proxyPass.";
      }
      {
        assertion = fallbacks == [ ];
        message = "acmeFallbackHost on ${lib.concatStringsSep ", " fallbacks} forwards requests the upstream checks do not read. Use the location's proxyPass.";
      }
      {
        assertion = !lib.any forwards nginxStatements;
        message = "an nginx config text sets proxy_pass or declares an upstream, which the upstream checks do not read. Use the location's proxyPass.";
      }
      {
        assertion = !lib.any logsQuery nginxStatements;
        message = "an nginx log_format records the query string or the referer, where clients pass tokens";
      }
      {
        assertion = !lib.any logsCombined nginxStatements;
        message = "an nginx access_log uses the default combined format, which records the query string";
      }
    ];

    services.nginx.enableReload = true;

    # nginx's default combined format logs the query string and referer, where clients such as ntfy pass tokens.
    services.nginx.commonHttpConfig = ''
      map $request_uri $request_path {
        "~^([^?]*)" $1;
      }
      map $http_referer $referer_path {
        "~^([^?]*)" $1;
      }
      log_format paths '$remote_addr - $remote_user [$time_local] '
                       '"$request_method $request_path $server_protocol" $status $body_bytes_sent '
                       '"$referer_path" "$http_user_agent"';
      access_log syslog:server=unix:/dev/log,nohostname paths;
    '';
  };
}
