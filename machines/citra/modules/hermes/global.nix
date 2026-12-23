# /etc/hermes applies to every profile, and no profile can override it: https://hermes-agent.nousresearch.com/docs/user-guide/managed-scope
{
  config,
  lib,
  stateDir,
  hostUrl,
}:
{
  settings = {
    # Codex CLI and Claude Code use single-use refresh tokens, so sharing them logs one out.
    auth.adopt_external_logins = false;
    # The answer "No thanks", which Hermes cannot save here. Without the version it asks again.
    telemetry.shared_metrics = {
      enabled = false;
      send = false;
      offer_version = 2;
    };
    onboarding = {
      profile_build = "off";
      # Hermes cannot save its "seen" marks in a config from the store, so the tips would repeat.
      seen = {
        busy_input_prompt = true;
        tool_progress_prompt = true;
      };
    };
    display.busy_ack_enabled = false;
    web.search_backend = "searxng";
    auxiliary =
      lib.genAttrs
        [
          "vision"
          "compression"
          "approval"
          "mcp"
          "title_generation"
          "tts_audio_tags"
          "triage_specifier"
          "kanban_decomposer"
          "profile_describer"
          "goal_judge"
          "curator"
          "monitor"
        ]
        (_: {
          provider = "openai-codex";
          model = "gpt-6-luna";
          reasoning_effort = "low";
        });

    gateway.platforms.discord.gateway_restart_notification = false;
    display.platforms.discord = {
      interim_assistant_messages = false;
      tool_progress = "off";
    };

    webapp = {
      enabled = true;
      host = "0.0.0.0";
      inherit (config.mulatta.reach.hermes-webapp) port;
      public_url = "https://hermes.mulatta.io";
    };
    dashboard = {
      trusted_proxies = [ config.containers.hermes.hostAddress ];
      oauth = {
        provider = "self-hosted";
        self_hosted = {
          issuer = "https://idm.mulatta.io/oauth2/openid/hermes";
          client_id = "hermes";
        };
      };
    };
  };

  environment = {
    HERMES_MEDIA_ALLOW_DIRS = "${stateDir}/workspace";
    DISCORD_ALLOWED_USERS = "529227359866322945";
    BROWSER_CDP_URL = hostUrl "neko-cdp";
    HINDSIGHT_API_URL = hostUrl "hindsight-api";
    HINDSIGHT_MODE = "local_external";
    SEARXNG_URL = hostUrl "searxng";
  };
}
