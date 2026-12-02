{
  config,
  lib,
  pkgs,
  ...
}:
let
  ca = pkgs.writeText "dure-root-ca.crt" config.dure.ca.rootCA;
in
{
  networking.naru.ed25519PrivateKeyFile =
    config.clan.core.vars.generators.naru.files.private-key.path;

  services.tincr.networks.naru.extraConfig = "StrictSubnets = yes";

  clan.core.vars.generators.naru = {
    files.private-key = {
      secret = true;
      owner = "root";
      group = "wheel";
      mode = "0400";
    };
    prompts.private-key = {
      description = "Naru Ed25519 private key";
      type = "multiline-hidden";
      persist = true;
    };
    script = ''
      cp "$prompts/private-key" "$out/private-key"
    '';
  };

  # Browsers on macOS trust the System keychain, not the bundle security.pki writes.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    if ! /usr/bin/security verify-cert -L -q -p basic -c ${ca}; then
      /usr/bin/security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain ${ca}
    fi
  '';

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "tinc.naru" ''
      exec ${config.services.tincr.networks.naru.package}/bin/tinc \
        --pidfile=/var/run/tincr-naru.pid \
        --config=/etc/tinc/naru "$@"
    '')
  ];
}
