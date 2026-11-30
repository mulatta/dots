{
  _class = "clan.service";

  manifest = {
    name = "monitoring";
    description = "Collect host metrics from every agent into a server over Naru.";
    categories = [ "System" ];
    readme = builtins.readFile ./README.md;
    constraints = {
      maxInstances = 1;
      roles.server = {
        minMachines = 1;
        maxMachines = 1;
      };
    };
  };

  roles.server = {
    description = "Scrape every agent and keep 30 days of metrics.";
    perInstance =
      { roles, ... }:
      {
        nixosModule = import ./server/metrics.nix { agents = builtins.attrNames roles.agent.machines; };
      };
  };

  roles.agent = {
    description = "Expose telegraf metrics to the server over Naru.";
    perInstance =
      { roles, ... }:
      {
        nixosModule = import ./agent.nix { servers = builtins.attrNames roles.server.machines; };
      };
  };
}
