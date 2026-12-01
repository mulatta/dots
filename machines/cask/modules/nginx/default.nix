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

  loopback = [
    "127.0.0.1"
    "[::1]"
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
in
{
  imports = [
    ./hermes.nix
    ./hindsight.nix
    ./home-assistant.nix
    ./jellyfin.nix
    ./linkwarden.nix
    ./miniflux.nix
    ./mulatta-io.nix
    ./neko.nix
    ./nixbot.nix
    ./nextcloud.nix
    ./paperless.nix
    ./reach.nix
    ./rustfs.nix
    ./security-txt.nix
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

          config = {
            listen = lib.mkDefault [
              (plain "0.0.0.0")
              (tls "0.0.0.0")
            ];
            locations = lib.mkMerge [
              (lib.mkIf (served && name != publicDomain) {
                "= /.well-known/security.txt".return = "308 https://${publicDomain}/.well-known/security.txt";
              })
              (lib.mkIf hidden { "= /robots.txt".alias = noRobots; })
            ];
            extraConfig = lib.mkIf hidden ''
              add_header X-Robots-Tag "noindex, nofollow" always;
            '';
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
      "ca.x".listen = map plain loopback ++ map tls loopback;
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
  };
}
