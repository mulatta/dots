{
  self,
  config,
  lib,
  pkgs,
  ...
}:
let
  domain = "hs.mulatta.io";
  # headscale assigns this at registration; re-registering citra changes it.
  tailnetIPs.citra = "100.64.0.1";
  # mulatta.tailnetNames also puts a name on the host's certificate, which SIP without TLS does not need.
  uncertifiedNames.citra = [ "asterisk" ];
  # MagicDNS takes only A and AAAA records, so service names point at addresses.
  extraRecords = lib.concatLists (
    lib.mapAttrsToList (
      host: address:
      map (name: {
        name = "${name}.ts.mulatta.io";
        type = "A";
        value = address;
      }) (self.nixosConfigurations.${host}.config.mulatta.tailnetNames ++ uncertifiedNames.${host} or [ ])
    ) tailnetIPs
  );
  namedHosts = lib.attrNames (
    lib.filterAttrs (
      _: machine: machine.config.mulatta.tailnetNames or [ ] != [ ]
    ) self.nixosConfigurations
  );
  port = 8089;
  oidcSecretPath = config.clan.core.vars.generators.kanidm-headscale-oidc.files.headscale-secret.path;
  aclPolicy = {
    tagOwners."tag:citra" = [ "seungwon@" ];
    tagOwners."tag:psi" = [ "seungwon@" ];
    acls = [
      {
        action = "accept";
        src = [ "seungwon@" ];
        dst = [ "tag:citra:443,8440-8459" ];
      }
      {
        action = "accept";
        proto = "tcp";
        src = [ "seungwon@" ];
        dst = [ "tag:citra:5060" ];
      }
      {
        action = "accept";
        proto = "udp";
        src = [ "seungwon@" ];
        dst = [ "tag:citra:10000-10007" ];
      }
      # psi runs tailscaled in userspace mode, which hands every tailnet port to its loopback.
      {
        action = "accept";
        src = [ "tag:citra" ];
        dst = [ "tag:psi:8900-8909" ];
      }
    ];
  };
in
{
  assertions = [
    {
      assertion = lib.all (host: tailnetIPs ? ${host}) namedHosts;
      message = "headscale: add the tailnet address of every host with mulatta.tailnetNames to tailnetIPs";
    }
    {
      assertion = config.services.headscale.settings.policy.mode == "file";
      message = "headscale: the policy check reads policy.path, which serve ignores unless policy.mode is file";
    }
  ];

  services.headscale = {
    enable = true;
    address = "127.0.0.1";
    inherit port;
    settings = {
      server_url = "https://${domain}";
      dns = {
        magic_dns = true;
        # MagicDNS must not capture the control server's domain.
        base_domain = "ts.mulatta.io";
        extra_records = extraRecords;
        override_local_dns = false;
      };
      oidc = {
        issuer = "https://idm.mulatta.io/oauth2/openid/headscale";
        client_id = "headscale";
        client_secret_path = oidcSecretPath;
        scope = [
          "openid"
          "email"
          "profile"
        ];
        pkce = {
          enabled = true;
          method = "S256";
        };
      };
      # Tagged nodes such as citra do not expire.
      node.expiry = "30d";
      logtail.enabled = false;
      policy = {
        mode = "file";
        path = pkgs.writeText "headscale-policy.json" (builtins.toJSON aclPolicy);
      };
    };
  };

  system.checks = [
    (pkgs.runCommand "headscale-policy-check"
      {
        nativeBuildInputs = [ config.services.headscale.package ];
      }
      ''
        echo fake > "$TMPDIR/oidc-secret"
        substitute ${config.services.headscale.configFile} "$TMPDIR/config.yaml" \
          --replace-fail "path: ${config.services.headscale.settings.database.sqlite.path}" \
            "path: $TMPDIR/db.sqlite" \
          --replace-fail "client_secret_path: ${oidcSecretPath}" \
            "client_secret_path: $TMPDIR/oidc-secret"
        headscale --config "$TMPDIR/config.yaml" --force \
          policy check --bypass-grpc-and-access-database-directly \
          -f ${config.services.headscale.settings.policy.path}
        touch "$out"
      ''
    )
  ];

  # headscale's Noise streams are long-lived and must stay unbuffered.
  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_buffering off;
        proxy_request_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
      '';
    };
  };

  # headscale exits if OIDC discovery through nginx to kanidm fails at startup.
  systemd.services.headscale = {
    after = [
      "kanidm.service"
      "nginx.service"
    ];
    wants = [
      "kanidm.service"
      "nginx.service"
    ];
  };
}
