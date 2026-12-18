{ pkgs, ... }:
{
  services.kanidm.provision.persons.noa = {
    displayName = "Noa";
    mailAddresses = [ "noa@mulatta.io" ];
    enableUnix = true;
  };

  clan.core.vars.generators.noa-password = {
    share = true;
    files.password = {
      secret = true;
      restartUnits = [ "kanidm-posix-passwords.service" ];
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      openssl rand -base64 32 | tr -d '\n' > "$out/password"
    '';
  };
}
