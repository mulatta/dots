{ config, lib, ... }:
let
  probed = lib.concatMap (input: lib.toList (input.tags.acme_cert or [ ])) (
    config.services.telegraf.extraConfig.inputs.x509_cert or [ ]
  );
  unprobed = lib.subtractLists probed (lib.attrNames config.security.acme.certs);
in
{
  # ACME (Let's Encrypt) defaults
  security.acme = {
    acceptTerms = true;
    defaults.email = "acme@mulatta.io";
  };

  assertions = [
    {
      assertion = !config.services.telegraf.enable || unprobed == [ ];
      message = "${config.networking.hostName} has ACME certificates ${lib.concatStringsSep ", " unprobed} that no expiry alert watches. Add a services.telegraf.extraConfig.inputs.x509_cert entry whose sources reach the endpoint serving the certificate and whose tags.acme_cert names it.";
    }
  ];
}
