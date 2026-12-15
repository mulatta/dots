let
  keyId = host: "${host}.acme.mulatta.io";
  tsig = pkgs: host: {
    share = true;
    files."knot-key.conf".secret = true;
    files.secret.secret = true;
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      secret=$(openssl rand -base64 32 | tr -d '\n')
      printf '%s' "$secret" > "$out/secret"
      cat > "$out/knot-key.conf" <<EOF
      key:
        - id: ${keyId host}
          algorithm: hmac-sha256
          secret: $secret
      EOF
    '';
  };
in
{
  _class = "clan.service";

  manifest = {
    name = "acme-knot";
    description = "Answer each client's ACME DNS-01 challenges from knot on the server.";
    categories = [ "Network" ];
    readme = builtins.readFile ./README.md;
    constraints = {
      maxInstances = 1;
      roles.server = {
        minMachines = 1;
        maxMachines = 1;
      };
    };
  };

  roles.client = {
    description = "Certify <host>.ts.mulatta.io and its tailnet names through rfc2136 on the server.";
    perInstance =
      { machine, ... }:
      {
        nixosModule =
          {
            config,
            lib,
            pkgs,
            ...
          }:
          let
            generator = "acme-tsig-${machine.name}";
          in
          {
            options.mulatta.tailnetNames = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Service names under ts.mulatta.io that this host serves and certifies.";
            };

            config.clan.core.vars.generators.${generator} = tsig pkgs machine.name;

            config.security.acme.certs."${machine.name}.ts.mulatta.io" = {
              extraDomainNames = map (name: "${name}.ts.mulatta.io") config.mulatta.tailnetNames;
              dnsProvider = "rfc2136";
              environmentFile = pkgs.writeText "acme-rfc2136.env" ''
                RFC2136_NAMESERVER=ns1.mulatta.io
                RFC2136_TSIG_KEY=${keyId machine.name}.
                RFC2136_TSIG_ALGORITHM=hmac-sha256.
              '';
              credentialFiles.RFC2136_TSIG_SECRET_FILE =
                config.clan.core.vars.generators.${generator}.files.secret.path;
            };
          };
      };
  };

  roles.server = {
    description = "Serve acme.mulatta.io from knot and let each client's key update only its own record.";
    perInstance =
      { roles, ... }:
      {
        nixosModule =
          {
            self,
            config,
            lib,
            pkgs,
            ...
          }:
          let
            hosts = builtins.attrNames roles.client.machines;
          in
          {
            options.mulatta.acmeZoneRecords = lib.mkOption {
              type = lib.types.lines;
              readOnly = true;
              description = "Records the mulatta.io zone needs to delegate acme.mulatta.io and point each client's challenge names into it.";
            };

            config = {
              clan.core.vars.generators = lib.genAttrs' hosts (
                host:
                lib.nameValuePair "acme-tsig-${host}" (
                  lib.mkMerge [
                    (tsig pkgs host)
                    {
                      files."knot-key.conf" = {
                        owner = "knot";
                        restartUnits = [ "knot.service" ];
                      };
                    }
                  ]
                )
              );

              # Mirrors terraform/cloudflare/dns.tf while Cloudflare stays authoritative, until #435.
              mulatta.acmeZoneRecords = ''
                acme IN NS ns1.mulatta.io.
                ${lib.concatMapStrings (
                  host:
                  lib.concatMapStrings (name: ''
                    _acme-challenge.${name}.ts IN CNAME ${keyId host}.
                  '') ([ host ] ++ self.nixosConfigurations.${host}.config.mulatta.tailnetNames)
                ) hosts}'';

              mulatta.knotKeys = lib.mkAfter (
                map (host: {
                  path = config.clan.core.vars.generators."acme-tsig-${host}".files."knot-key.conf".path;
                  ids = [ (keyId host) ];
                }) hosts
              );

              services.knot = {
                # An ACL with no key would accept unsigned updates.
                settings.acl = lib.mkAfter (
                  lib.optional (hosts != [ ]) {
                    id = "acme_update";
                    key = map keyId hosts;
                    action = "update";
                    update-owner = "key";
                    update-owner-match = "equal";
                    update-type = [ "TXT" ];
                  }
                );
                settings.zone = lib.mkAfter [
                  {
                    domain = "acme.mulatta.io";
                    file = "${pkgs.writeText "acme.mulatta.io.zone" ''
                      $ORIGIN acme.mulatta.io.
                      $TTL 60
                      @ IN SOA ns1.mulatta.io. hostmaster.mulatta.io. 1 3600 600 604800 60
                      @ IN NS ns1.mulatta.io.
                    ''}";
                    acl = lib.optional (hosts != [ ]) "acme_update";
                    zonefile-sync = "-1";
                    zonefile-load = "difference-no-serial";
                    journal-content = "all";
                  }
                ];
              };
            };
          };
      };
  };
}
