{
  lib,
  vars,
  hostUrl,
  aiPkgs,
  hermes-agent,
  puppetroidPkgs,
}:
let
  puppetroidChat =
    platform:
    let
      env = lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] platform);
    in
    {
      source = puppetroidPkgs."${platform}-hermes".override { inherit hermes-agent; };
      settings = {
        gateway.platforms.${platform} = {
          enabled = true;
          url = hostUrl platform;
          # Hermes' default posts a pairing code into the chat of a sender it does not know.
          unauthorized_dm_behavior = "ignore";
          # Hermes lets every sender run every slash command while these lists are empty.
          allow_admin_from = [ "nobody" ];
          group_allow_admin_from = [ "nobody" ];
          gateway_restart_notification = false;
          require_mention = true;
        };
        display.platforms.${platform} = {
          interim_assistant_messages = false;
          tool_progress = "off";
          long_running_notifications = false;
          suppress_warning_notifications = true;
        };
      };
      secrets."${env}_TOKEN" = vars.puppetroid-client-hermes.files.token;
    };
in
{
  hindsight = {
    source = "${aiPkgs.hindsight-client.src}/hindsight-integrations/hermes";
    pythonPackages = [ aiPkgs.hindsight-client ];
    isMemoryProvider = true;
    environment = profile: {
      HINDSIGHT_BANK_ID = profile;
      HINDSIGHT_RECALL_INDICATOR = "false";
      HINDSIGHT_RETAIN_INDICATOR = "false";
    };
    secrets.HINDSIGHT_API_KEY = vars.hindsight.files.api-key;
  };
  puppetroid-call = {
    source = puppetroidPkgs.puppetroid-call-hermes;
    settings.plugins.entries.puppetroid-call = import ./call.nix;
    secrets.AGENTGATEWAY_TOKEN = vars.agentgateway-client-seungwon.files.token;
  };
}
// lib.genAttrs [ "puppetroid-kakaotalk" "puppetroid-sms" ] puppetroidChat
