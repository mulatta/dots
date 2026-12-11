{
  config,
  lib,
  pkgs,
  ...
}:
let
  publicDomain = "mulatta.io";
  isPublic = name: name == publicDomain || lib.hasSuffix ".${publicDomain}" name;
  publicVhostNames = lib.filter isPublic (builtins.attrNames config.services.nginx.virtualHosts);
  usesSharedCert =
    name:
    let
      vhost = config.services.nginx.virtualHosts.${name};
    in
    vhost.forceSSL && vhost.useACMEHost == publicDomain;
  withoutSharedCert = lib.filter (name: !usesSharedCert name) publicVhostNames;

  noRobots = pkgs.writeText "robots.txt" ''
    User-agent: *
    Disallow: /
  '';

  identityHeaders = [
    "Remote-Email"
    "Remote-User"
    "X-Access-Token"
    "X-Auth-Request-Access-Token"
    "X-Auth-Request-Email"
    "X-Auth-Request-Groups"
    "X-Auth-Request-Preferred-Username"
    "X-Auth-Request-User"
    "X-Email"
    "X-Forwarded-Access-Token"
    "X-Forwarded-Email"
    "X-Forwarded-Groups"
    "X-Forwarded-Preferred-Username"
    "X-Forwarded-User"
  ];
  clearIdentity = lib.concatMapStrings (header: "proxy_set_header ${header} \"\";\n") identityHeaders;

  loopback = [
    "127.0.0.1"
    "[::1]"
  ];
  naru = [
    config.networking.naru.ipv4
    "[${config.networking.naru.ipv6}]"
  ];
  plain = addr: {
    inherit addr;
    port = 80;
  };
  tls = addr: {
    inherit addr;
    port = 443;
    ssl = true;
  };
  both = addrs: map plain addrs ++ map tls addrs;
in
{
  imports = [
    ./agentsview.nix
    ./msgvault.nix
    ./hermes.nix
    ./hindsight.nix
    ./home-assistant.nix
    ./jellyfin.nix
    ./linkwarden.nix
    ./metrics.nix
    ./miniflux.nix
    ./mulatta-io.nix
    ./neko.nix
    ./nixbot.nix
    ./nextcloud.nix
    ./paperless.nix
    ./reach.nix
    ./rustfs.nix
    ./sparkyfitness.nix
    ./trek.nix
  ];

  options.services.nginx.virtualHosts = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        let
          served = isPublic name && config.globalRedirect == null;
          hidden = served && !config.mulatta.indexed;
        in
        {
          options.mulatta.indexed = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Whether search engines may list this vhost.";
          };

          options.locations = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { config, ... }:
                {
                  config.extraConfig = lib.mkIf (config.proxyPass != null) (lib.mkBefore clearIdentity);
                }
              )
            );
          };

          config = {
            # The wildcard covers the Naru IPv4 address, but a vhost that names it would hide every vhost that does not.
            listen = lib.mkDefault (both ([ "0.0.0.0" ] ++ naru));
            locations = lib.mkMerge [
              (lib.mkIf (served && name != publicDomain) {
                "= /.well-known/security.txt".return = "308 https://${publicDomain}/.well-known/security.txt";
              })
              (lib.mkIf hidden { "= /robots.txt".alias = noRobots; })
            ];
            extraConfig = lib.mkMerge [
              # Overrides the shared http-level access_log; forceSSL redirect servers have no hook and keep it.
              ''
                access_log syslog:server=unix:/dev/log,nohostname json;
              ''
              (lib.mkIf hidden ''
                add_header X-Robots-Tag "noindex, nofollow" always;
              '')
            ];
          };
        }
      )
    );
  };

  config = {
    assertions = [
      {
        assertion = withoutSharedCert == [ ];
        message = "nginx vhosts ${lib.concatStringsSep ", " withoutSharedCert} are under ${publicDomain} and need forceSSL = true and useACMEHost = \"${publicDomain}\"";
      }
    ];

    services.nginx.virtualHosts = {
      "_" = {
        default = true;
        rejectSSL = true;
        locations."/".return = "444";
      };
      "ca.n".listen = both naru;
      localhost.listen = map plain loopback;
    };

    services.nginx = {
      # srvos's nginx mixin without its access_log line, which types.lines cannot drop.
      enable = true;
      statusPage = lib.mkDefault true;
      recommendedBrotliSettings = lib.mkDefault true;
      recommendedGzipSettings = lib.mkDefault true;
      recommendedOptimisation = lib.mkDefault true;
      recommendedProxySettings = lib.mkDefault true;
      recommendedTlsSettings = lib.mkDefault true;
      resolver.addresses = map (
        addr: if lib.hasInfix ":" addr then "[${addr}]" else addr
      ) config.networking.nameservers;
      proxyTimeout = "3600s";
      appendHttpConfig = ''
        proxy_headers_hash_max_size 1024;
        proxy_headers_hash_bucket_size 128;

        map $uri $block_dotted {
          default 0;
          "~^/\.well-known/" 0;
          "~^/\."            1;
        }
      '';
      commonHttpConfig = ''
        add_header_inherit merge;
        add_header Strict-Transport-Security 'max-age=31536000; includeSubDomains; preload' always;

        log_format json escape=json '{'
          '"time":"$time_iso8601",'
          '"vhost":"$host",'
          '"remote_addr":"$remote_addr",'
          '"method":"$request_method",'
          '"uri":"$uri",'
          '"status":"$status",'
          '"body_bytes_sent":"$body_bytes_sent",'
          '"request_length":"$request_length",'
          '"request_time":"$request_time",'
          '"upstream_connect_time":"$upstream_connect_time",'
          '"upstream_header_time":"$upstream_header_time",'
          '"upstream_response_time":"$upstream_response_time",'
          '"http_user_agent":"$http_user_agent"'
        '}';
      '';
    };

    services.logrotate.enable = true;

    networking.firewall = {
      allowedTCPPorts = [
        80
        443
      ];
    };

    security.acme = {
      acceptTerms = true;
      defaults = {
        email = "acme@mulatta.io";
        server = "https://acme-v02.api.letsencrypt.org/directory";
      };
      certs.${publicDomain} = {
        domain = publicDomain;
        extraDomainNames = lib.sort builtins.lessThan (lib.remove publicDomain publicVhostNames);
        group = "nginx";
        keyType = "ec384";
        webroot = "/var/lib/acme/acme-challenge";
        postRun = "systemctl --no-block reload nginx.service";
      };
    };
    services.telegraf.extraConfig.inputs.x509_cert = [
      {
        sources = [ "https://${publicDomain}:443" ];
        tags.acme_cert = publicDomain;
      }
    ];
  };
}
