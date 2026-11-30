{
  _class = "clan.service";

  manifest = {
    name = "monitoring";
    description = "Collect host metrics and journals from every agent into a server over Naru.";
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
    description = "Scrape every agent, receive their journals, and keep 30 days of both.";
    perInstance =
      { roles, ... }:
      {
        nixosModule = import ./server {
          agents = builtins.attrNames roles.agent.machines;
          viewers = builtins.attrNames (roles.viewer.machines or { });
        };
      };
  };

  roles.agent = {
    description = "Expose telegraf metrics and ship the journal to the server over Naru.";
    perInstance =
      { roles, ... }:
      {
        nixosModule = import ./agent.nix { servers = builtins.attrNames roles.server.machines; };
      };
  };

  roles.viewer = {
    description = "Reach the server's metrics, logs, and alerts over Naru.";
    perInstance = _: { };
  };
}
