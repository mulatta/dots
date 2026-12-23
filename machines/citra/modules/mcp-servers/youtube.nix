{ config, pkgs, ... }:
{
  clan.core.vars.generators.youtube-mcp = {
    files.token = {
      secret = true;
      restartUnits = [ "youtube-mcp-token.service" ];
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      openssl rand -hex 32 > "$out/token"
    '';
  };

  # The flakelet installs youtube-mcp.service at runtime, and an activation restarts only the units
  # of the new system.
  systemd.services.youtube-mcp-token = {
    description = "Restart the YouTube MCP server for a new token";
    wantedBy = [ "multi-user.target" ];
    after = [ "flakelet-youtube-mcp.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${config.systemd.package}/bin/systemctl try-restart youtube-mcp.service";
    };
  };

  services.flakelets = {
    enable = true;
    services.youtube-mcp = {
      flake = "github:mulatta/mcp-servers";
      output = "flakelets.youtube";
      autoUpdate.enable = true;
      settings = {
        port = 8765;
        allowedHosts = [
          "localhost"
          "127.0.0.1"
          config.containers.hermes.hostAddress
        ];
        tokenFile = config.clan.core.vars.generators.youtube-mcp.files.token.path;
        writes = [ "all" ];
      };
    };
  };
}
