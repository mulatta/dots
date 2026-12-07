{
  config,
  lib,
  pkgs,
  ...
}:
let
  domain = "ca.n";
  published = generator: file: copy: {
    assertion =
      lib.trim config.clan.core.vars.generators.${generator}.files.${file}.value == lib.trim copy;
    message = "cask's ${file} differs from the one in dure. Publish it in dure, then update the dure input.";
  };
in
{
  # Naru members trust dure's copies of the root and intermediate, not the ones cask holds.
  assertions = [
    (published "step-ca" "ca.crt" config.dure.ca.rootCA)
    (published "step-intermediate-cert" "intermediate.crt" config.dure.ca.intermediateCA)
  ];

  clan.core.vars.generators = {
    # Root CA generator. Its key stays off every machine; regenerate the
    # intermediate from a checkout that can decrypt it.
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
            },
            "nameConstraints": {
              "critical": true,
              "permittedDNSDomains": ["n"]
            }
          }
        ''} "dure naru root ca" $out/ca.crt $out/ca.key \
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
  };

  systemd.services.step-ca.after = [ "postgresql.service" ];

  services.telegraf.extraConfig.inputs.x509_cert = [
    {
      sources = [ config.clan.core.vars.generators.step-intermediate-cert.files."intermediate.crt".path ];
    }
    {
      sources = [ "https://${domain}:443" ];
      tags.acme_cert = domain;
    }
  ];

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

  services.nginx.virtualHosts.${domain} = {
    addSSL = true;
    enableACME = true;
    locations."/".proxyPass = "https://127.0.0.1:${toString config.services.step-ca.port}";
    locations."= /ca.crt".alias =
      config.clan.core.vars.generators.step-intermediate-cert.files."intermediate.crt".path;
  };
}
