{ modules }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;

  secrets = "/run/test-secrets";

  runGenerator =
    name: generator:
    pkgs.runCommand "test-vars-${name}" { nativeBuildInputs = generator.runtimeInputs; } ''
      mkdir prompts "$out"
      export prompts="$PWD/prompts"
      ${lib.concatMapStrings (prompt: ''
        echo ${lib.escapeShellArg "made-up-${name}-${prompt}"} > "$prompts/${prompt}"
      '') (builtins.attrNames generator.prompts)}
      ${generator.script}
    '';
  vars = pkgs.linkFarm "test-vars" (
    lib.mapAttrs (name: generator: runGenerator name generator) config.clan.core.vars.generators
  );

  certificates = pkgs.runCommand "test-certificates" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir "$out"
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Test CA" \
      -addext "keyUsage=critical,keyCertSign" \
      -keyout ca-key.pem -out "$out/ca.pem"
    openssl req -newkey rsa:2048 -nodes -subj "/CN=mulatta.io" -keyout "$out/key.pem" -out leaf.csr
    openssl x509 -req -in leaf.csr -CA "$out/ca.pem" -CAkey ca-key.pem -days 3650 -out leaf.pem \
      -extfile <(echo "subjectAltName=DNS:mulatta.io,DNS:*.mulatta.io")
    cat leaf.pem "$out/ca.pem" > "$out/fullchain.pem"
    cp "$out/ca.pem" "$out/chain.pem"
  '';
in
{
  imports = [
    ../../../../../nixosModules/nginx
    ../../../../../nixosModules/postgresql.nix
    (modules + "/bulwark.nix")
    (modules + "/gitea")
    (modules + "/kanidm")
    (modules + "/network.nix")
    (modules + "/nginx")
    (modules + "/oauth2-proxy.nix")
    (modules + "/postgresql.nix")
    (modules + "/stalwart")
    (modules + "/vaultwarden.nix")
  ];

  options = {
    clan.core = {
      state = mkOption { type = types.anything; };
      vars.generators = mkOption {
        type = types.attrsOf (
          types.submodule (
            { name, ... }:
            let
              generator = name;
            in
            {
              freeformType = types.attrsOf types.anything;
              options = {
                script = mkOption { type = types.lines; };
                prompts = mkOption {
                  type = types.attrsOf types.anything;
                  default = { };
                };
                runtimeInputs = mkOption {
                  type = types.listOf types.package;
                  default = [ ];
                };
                files = mkOption {
                  type = types.attrsOf (
                    types.submodule (
                      { name, ... }:
                      {
                        freeformType = types.attrsOf types.anything;
                        options.path = mkOption {
                          type = types.str;
                          default = "${secrets}/${generator}/${name}";
                        };
                      }
                    )
                  );
                };
              };
            }
          )
        );
      };
    };
    disko = mkOption { type = types.anything; };
    networking.naru = mkOption { type = types.anything; };
  };

  config = {
    system.activationScripts.testSecrets = ''
      if [ ! -e ${secrets} ]; then
        cp -rL ${vars} ${secrets}
        chmod -R u=rwX,go=rX ${secrets}
      fi
    '';

    systemd.services = lib.mkMerge [
      (lib.concatMapAttrs (name: _cert: {
        "acme-${name}" = {
          path = lib.mkForce [ pkgs.coreutils ];
          script = lib.mkForce ''
            install -m 0640 ${certificates}/{chain,fullchain,key}.pem /tmp/out/
          '';
        };
        "acme-order-renew-${name}".script = lib.mkForce "true";
      }) config.security.acme.certs)
      (lib.mapAttrs' (
        name: _: lib.nameValuePair "oauth2-proxy-${name}" { enable = false; }
      ) config.mulatta.oauth2Proxy)
      {
        # Stand-ins for the certificate authority that the real machine trusts.
        bulwark.environment.NODE_EXTRA_CA_CERTS = "${certificates}/ca.pem";
        gitea.enable = false;
        vaultwarden.enable = false;
        kanidm-onboarding.enable = false;
        kanidm-mail-sender.enable = false;
      }
    ];
    security.pki.certificateFiles = [ "${certificates}/ca.pem" ];
    # Chromium reads its own certificate store, not the system's.
    systemd.tmpfiles.rules = [
      "L /root/.pki/nssdb - - - - ${
        pkgs.runCommand "test-nssdb" { nativeBuildInputs = [ pkgs.nssTools ]; } ''
          mkdir "$out"
          certutil -N -d "sql:$out" --empty-password
          certutil -A -d "sql:$out" -n test-ca -t C,, -i ${certificates}/ca.pem
        ''
      }"
    ];

    # step-ca.nix, which stays out of this machine, gives this host its certificate.
    services.nginx.virtualHosts."ca.n".rejectSSL = true;

    networking = {
      hostName = "cask";
      cask.interface = "eth1";
      nameservers = [ "127.0.0.1" ];
      naru = {
        ipv4 = "10.208.0.9";
        ipv6 = "fdec:ca5f::9";
      };
      hosts = {
        ${config.networking.cask.ipv4.address} = [
          "mulatta.io"
          "git.mulatta.io"
          "idm.mulatta.io"
          "mail.mulatta.io"
          "stalwart.mulatta.io"
        ];
        "10.208.0.1" = [
          "citra.n"
          "malt.n"
          "taps.n"
          "cask.n"
        ];
      };
    };
    services.dnsmasq = {
      enable = true;
      settings = {
        no-resolv = true;
        local = "/#/";
      };
    };
  };
}
