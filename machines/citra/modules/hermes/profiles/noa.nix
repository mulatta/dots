{
  lib,
  vars,
}:
{
  mcp = [
    "trek"
    "sparkyfitness"
    "youtube"
    "paperless"
  ];
  plugins = [ "hindsight" ];

  settings = {
    model = {
      default = "gpt-6.2-sol";
      provider = "openai-codex";
    };
    agent.reasoning_effort = "low";
    gateway.platforms.discord.home_channel = {
      platform = "discord";
      chat_id = "1557515680918675469";
    };
  };

  environment = {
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
