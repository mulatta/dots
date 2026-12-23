{
  lib,
  vars,
}:
{
  mcp = [
    "trek"
    "sparkyfitness"
    "youtube"
  ];
  plugins = [ "hindsight" ];

  settings = {
    model = {
      default = "gpt-6.1-sol";
      provider = "openai-codex";
      openai_runtime = "auto";
    };
    agent.reasoning_effort = "low";
    gateway.platforms.discord.home_channel = {
      platform = "discord";
      chat_id = "1557515680918675469";
    };
  };

  environment = {
    HERMES_INFERENCE_PROVIDER = "openai-codex";
    HERMES_INFERENCE_MODEL = "gpt-6.1-sol";
    HERMES_MODEL = "gpt-6.1-sol";
    HINDSIGHT_BANK_ID = "hermes";
    DISCORD_FREE_RESPONSE_CHANNELS = lib.concatStringsSep "," (
      lib.attrValues {
        noa = "1558545862228058273";
        papers = "1558649413650481272";
      }
    );
  };

  secrets.DISCORD_BOT_TOKEN = vars.hermes-discord.files.bot-token;
}
