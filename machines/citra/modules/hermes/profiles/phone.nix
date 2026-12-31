# The side of Hermes that talks on the phone. It knows only the purpose that the chat wrote down.
{ hostUrl, ... }:
{
  plugins = [ "puppetroid-call" ];

  persona = "You talk on the phone for the person who asked for the call. Be warm and brief, and come to the point.";

  settings = {
    model = {
      default = "local/glimmer";
      provider = "agentgateway";
      # The gateway's list of models does not tell it.
      context_length = 65536;
    };
    providers.agentgateway = {
      base_url = "${hostUrl "agentgateway"}/v1";
      key_env = "AGENTGATEWAY_TOKEN";
    };
    agent.reasoning_effort = "low";
    # A call has one tool. Behind the search, the model would ask for its description first.
    tools.tool_search.enabled = "off";
  };
}
