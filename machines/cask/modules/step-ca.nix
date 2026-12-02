{
  config,
  lib,
  pkgs,
  ...
}:
let
  domain = "ca.n";
in
{
  # Naru members trust dure's copy of the intermediate, not the one cask signs with.
  assertions = [
    {
      assertion =
        lib.trim config.clan.core.vars.generators.step-intermediate-cert.files."intermediate.crt".value
        == lib.trim config.dure.ca.intermediateCA;
      message = "cask signs with an intermediate that differs from modules/ca/intermediate-ca.crt in dure. Publish cask's intermediate in dure, then update the dure input.";
    }
  ];

  clan.core.vars.generators = {
    # Root CA generator
    "step-ca" = {
      files."ca.key" = {
        secret = true;
        deploy = false;
      };
      files."ca.crt".secret = false;
      runtimeInputs = [ pkgs.step-cli ];
      script = ''
        step certificate create --template ${pkgs.writeText "root.tmpl" ''
          {
            "subject": {{ toJson .Subject }},
            "issuer": {{ toJson .Subject }},
            "keyUsage": ["certSign", "crlSign"],
            "basicConstraints": {
              "isCA": true,
              "maxPathLen": 1
            }
          }
        ''} "dure root ca" $out/ca.crt $out/ca.key \
          --kty EC --curve P-256 \
          --not-after 87600h \
          --no-password --insecure
      '';
    };

    # Intermediate key generator
    "step-intermediate-key" = {
      files."intermediate.key" = {
        secret = true;
        deploy = true;
        owner = "step-ca";
        group = "step-ca";
      };
      runtimeInputs = [ pkgs.step-cli ];
      script = ''
        step crypto keypair --kty EC --curve P-256 --no-password --insecure $out/intermediate.pub $out/intermediate.key
      '';
    };

    # Intermediate certificate generator
    "step-intermediate-cert" = {
      files."intermediate.crt".secret = false;
      dependencies = [
        "step-ca"
        "step-intermediate-key"
      ];
      runtimeInputs = [ pkgs.step-cli ];
      script = ''
        step certificate create \
          --ca $in/step-ca/ca.crt \
          --ca-key $in/step-ca/ca.key \
          --ca-password-file /dev/null \
          --key $in/step-intermediate-key/intermediate.key \
          --template ${./intermediate.tmpl} \
          --not-after 8760h \
          --no-password --insecure \
          "dure intermediate ca" \
          $out/intermediate.crt
      '';
    };

    # Hercules-style effect secret for scheduled intermediate renewal.
    "dure-ca-renew-effect-secrets" = {
      files.secrets.secret = true;
      dependencies = [
        "step-ca"
        "step-intermediate-key"
      ];
      runtimeInputs = [ pkgs.jq ];
      script = ''
        jq -n \
          --rawfile ca_crt $in/step-ca/ca.crt \
          --rawfile ca_key $in/step-ca/ca.key \
          --rawfile intermediate_key $in/step-intermediate-key/intermediate.key \
          '{ "dure-ca": { data: { "ca.crt": $ca_crt, "ca.key": $ca_key, "intermediate.key": $intermediate_key }, condition: "isDefaultBranch" } }' \
          > $out/secrets
      '';
    };
  };

  systemd.services.step-ca.after = [ "postgresql.service" ];

  services.step-ca = {
    enable = true;
    intermediatePasswordFile = "/dev/null";
    address = "0.0.0.0";
    port = 1443;
    settings = {
      root = config.clan.core.vars.generators.step-ca.files."ca.crt".path;
      crt = config.clan.core.vars.generators.step-intermediate-cert.files."intermediate.crt".path;
      key = config.clan.core.vars.generators.step-intermediate-key.files."intermediate.key".path;
      dnsNames = [ domain ];
      logger.format = "text";
      db = {
        type = "postgresql";
        dataSource = "postgresql:///step-ca?host=/run/postgresql";
      };
      authority = {
        provisioners = [
          {
            type = "ACME";
            name = "acme";
            forceCN = true;
          }
        ];
        claims = {
          maxTLSCertDuration = "2160h"; # 90 days
          defaultTLSCertDuration = "2160h";
        };
        backdate = "1m0s";
      };
      tls = {
        cipherSuites = [
          "TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256"
          "TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256"
        ];
        minVersion = 1.2;
        maxVersion = 1.3;
        renegotiation = false;
      };
    };
  };
  security.acme.certs.${domain}.server =
    "https://${domain}:${toString config.services.step-ca.port}/acme/acme/directory";
  # Until dure lists ca.n as an alias of cask, only this entry resolves it.
  networking.hosts."127.0.0.1" = [ domain ];

  services.nginx.virtualHosts.${domain} = {
    addSSL = true;
    enableACME = true;
    # nixosModules/nginx.nix admits only Naru sources to a .n vhost; step-ca validates over loopback.
    extraConfig = ''
      allow 127.0.0.1;
      allow ::1;
    '';
    locations."/".proxyPass = "https://localhost:${toString config.services.step-ca.port}";
    locations."= /ca.crt".alias =
      config.clan.core.vars.generators.step-intermediate-cert.files."intermediate.crt".path;
  };
}
