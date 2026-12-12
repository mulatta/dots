{
  config,
  pkgs,
  self,
  ...
}:
let
  citra = self.nixosConfigurations.citra.config;
in
{
  clan.core.vars.generators.msgvault = import ../nixosModules/msgvault/api-key.nix {
    inherit pkgs;
    owner = config.system.primaryUser;
  };

  environment.systemPackages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.msgvault ];

  # Naru encrypts the link, and msgvault refuses plain HTTP to a remote without this.
  environment.variables = {
    MSGVAULT_REMOTE_URL = "http://citra.n:${toString citra.mulatta.reach.msgvault-api.port}";
    MSGVAULT_REMOTE_API_KEY_FILE = config.clan.core.vars.generators.msgvault.files.api-key.path;
    MSGVAULT_REMOTE_ALLOW_INSECURE = "1";
  };
}
