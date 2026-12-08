{
  self,
  config,
  lib,
  pkgs,
  ...
}:
let
  ipv4 = config.networking.cask.ipv4.address;
  ipv6 = config.networking.cask.ipv6.address;
  publicZone = pkgs.writeText "mulatta.io.zone" ''
    ${builtins.replaceStrings [ "@SERVICE_IPV4@" "@SERVICE_IPV6@" ] [ ipv4 ipv6 ] (
      builtins.readFile ./mulatta.io.zone
    )}
    ${config.mulatta.acmeZoneRecords}
  '';
  heKey = "52cc052c-fb0c-444c-9056-17c32c18d9bb.uniq.mulatta.io";
  includes = lib.concatMapStrings (file: "include: ${file}\n");
in
{
  options.mulatta.knotKeys = lib.mkOption {
    type = lib.types.listOf (
      lib.types.submodule {
        options.path = lib.mkOption { type = lib.types.str; };
        options.ids = lib.mkOption { type = lib.types.listOf lib.types.str; };
      }
    );
    description = "knot's runtime key files, each with the key ids it defines.";
  };

  config = {
    mulatta.knotKeys = [
      {
        path = config.sops.secrets."knot-keys.conf".path;
        ids = [ heKey ];
      }
    ];

    sops.secrets."knot-keys.conf" = {
      owner = "knot";
      restartUnits = [ "knot.service" ];
    };

    services.knot = {
      enable = true;
      keyFiles = map (key: key.path) config.mulatta.knotKeys;
      settings = {
        server.listen = [
          "${ipv4}@53"
          "${ipv6}@53"
        ];

        remote = [
          {
            id = "he_ip4";
            address = "216.218.130.2";
          }
        ];

        acl = [
          {
            id = "he_acl";
            key = heKey;
            action = "transfer";
          }
        ];

        template = [
          {
            id = "default";
            semantic-checks = "on";
          }
          {
            id = "master";
            semantic-checks = "on";
            notify = [ "he_ip4" ];
            acl = [ "he_acl" ];
            zonefile-sync = "-1";
            zonefile-load = "difference-no-serial";
            serial-policy = "dateserial";
            journal-content = "all";
          }
        ];

        # Shadow answers establish cask before delegation or resolver changes
        # make these zones part of production resolution.
        zone = [
          {
            domain = "n";
            file = "${self.inputs.dure.packages.${pkgs.stdenv.hostPlatform.system}.n-zone}";
          }
          {
            domain = "i";
            file = "${self.inputs.dure.packages.${pkgs.stdenv.hostPlatform.system}.i-zone}";
          }
          {
            domain = "mulatta.io";
            file = "${publicZone}";
            template = "master";
          }
        ];
      };
    };
    # Upstream turns checkConfig off whenever keyFiles is set, as the key files exist only at runtime.
    system.checks = [
      (pkgs.runCommand "knot-check" { nativeBuildInputs = [ config.services.knot.package ]; } ''
        substitute ${config.environment.etc."knot/knot.conf".source} knot.conf --replace-fail ${
          lib.escapeShellArgs [
            (includes (map (key: key.path) config.mulatta.knotKeys))
            (includes (
              map (
                key:
                pkgs.writeText "knot-fake-key.conf" (
                  lib.concatMapStrings (id: ''
                    key:
                      - id: ${id}
                        algorithm: hmac-sha256
                        secret: ZmFrZQ==
                  '') key.ids
                )
              ) config.mulatta.knotKeys
            ))
          ]
        }
        knotc --config=knot.conf zone-check
        touch "$out"
      '')
    ];
    networking.firewall.allowedTCPPorts = [ 53 ];
    networking.firewall.allowedUDPPorts = [ 53 ];
  };
}
