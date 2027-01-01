{
  lib,
  vars,
  ...
}:
{
  mcp = [
    "trek"
    "sparkyfitness"
    "youtube"
    "screen"
  ];
  plugins = [
    "hindsight"
    "puppetroid-call"
    "puppetroid-kakaotalk"
    "puppetroid-sms"
  ];

  settings = {
    model = {
      default = "gpt-6.2-sol";
      provider = "openai-codex";
    };
    agent.reasoning_effort = "low";
    display.busy_input_mode = "queue";
    # Hermes cannot save the answer "always" in a config from the store, so it would ask at every /new.
    approvals.destructive_slash_confirm = false;
    gateway.platforms = {
      discord.home_channel = {
        platform = "discord";
        chat_id = "1557515680918675469";
      };
      puppetroid-kakaotalk = {
        allow_admin_from = "\${env:PUPPETROID_KAKAOTALK_ADMIN_USERS}";
        # The owner names the chat `me` on pint with `chats alias`, so no KakaoTalk ID is written here.
        home_channel = {
          platform = "puppetroid-kakaotalk";
          chat_id = "me";
        };
      };
    };
  };

  environment = {
    HINDSIGHT_BANK_ID = "hermes";
    # The allowlists of the adapters on pint decide which chats arrive.
    PUPPETROID_KAKAOTALK_ALLOW_ALL_USERS = "true";
    PUPPETROID_SMS_ALLOW_ALL_USERS = "true";
    DISCORD_FREE_RESPONSE_CHANNELS = lib.concatStringsSep "," (
      lib.attrValues {
        noa = "1558545862228058273";
        papers = "1558649413650481272";
      }
    );
  };

  secrets = {
    DISCORD_BOT_TOKEN = vars.hermes-discord.files.bot-token;
    PUPPETROID_KAKAOTALK_ADMIN_USERS = vars.hermes-kakaotalk-admin.files.sender-keys;
  };
}
