{ config, ... }:
let
  youtube = config.services.flakelets.services.youtube-mcp.settings;
in
{
  containers.hermes.config.services.hermes.profiles.noa.mcpServers = {
    trek = {
      url = "https://trek.mulatta.io/mcp";
      auth = "oauth";
    };
    # SparkyFitness issues user-scoped API keys, not MCP OAuth tokens.
    sparkyfitness = {
      url = "https://fitness.mulatta.io/mcp";
      bearerTokenCredential = "noa-sparkyfitness-api-key";
    };
    youtube = {
      url = "http://${config.containers.hermes.hostAddress}:${toString youtube.port}/mcp";
      bearerTokenCredential = "noa-youtube-mcp-token";
      trust = "untrusted";
    };
  };

  clan.core.vars.generators.hermes-sparkyfitness.prompts.api-key = {
    description = "SparkyFitness ordinary-user API key for Hermes MCP";
    type = "hidden";
    persist = true;
  };
}
