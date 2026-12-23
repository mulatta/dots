{ vars, hostUrl }:
{
  trek.settings = {
    url = "https://trek.mulatta.io/mcp";
    auth = "oauth";
    trust = "full";
  };
  sparkyfitness = {
    token = vars.hermes-sparkyfitness.files.api-key;
    settings = {
      url = "https://fitness.mulatta.io/mcp";
      trust = "full";
    };
  };
  youtube = {
    token = vars.youtube-mcp.files.token;
    settings = {
      url = "${hostUrl "youtube-mcp"}/mcp";
      trust = "untrusted";
    };
  };
}
