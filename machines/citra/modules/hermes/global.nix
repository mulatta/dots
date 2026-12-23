# /etc/hermes applies to every profile, and no profile can override it: https://hermes-agent.nousresearch.com/docs/user-guide/managed-scope
{
  lib,
  stateDir,
  hostUrl,
}:
{
  settings = {
    # Codex CLI and Claude Code use single-use refresh tokens, so sharing them logs one out.
    auth.adopt_external_logins = false;
    onboarding.profile_build = "off";
    web.search_backend = "searxng";
    compression = {
      codex_gpt55_autoraise = true;
      codex_gpt55_autoraise_notice = false;
    };
    auxiliary =
      lib.genAttrs
        [
          "vision"
          "compression"
          "skills_hub"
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
        })
      // {
        memory_query_rewrite = {
          provider = "openai-codex";
          model = "gpt-6-luna";
          reasoning_effort = "none";
        };
      };

    gateway.platforms.discord.gateway_restart_notification = false;
    display.platforms.discord = {
      interim_assistant_messages = false;
      tool_progress = "off";
    };

    dashboard = {
      public_url = "https://hermes.mulatta.io";
      oauth = {
        provider = "self-hosted";
        self_hosted = {
          issuer = "https://idm.mulatta.io/oauth2/openid/hermes";
          client_id = "hermes";
          scopes = "openid profile email";
        };
      };
    };
  };

  environment = {
    HERMES_MEDIA_ALLOW_DIRS = "${stateDir}/workspace";
    DISCORD_ALLOWED_USERS = "529227359866322945";
    DISCORD_REQUIRE_MENTION = "true";
    DISCORD_AUTO_THREAD = "true";
    BROWSER_CDP_URL = hostUrl "neko-cdp";
    HINDSIGHT_API_URL = hostUrl "hindsight-api";
    HINDSIGHT_MODE = "local_external";
    SEARXNG_URL = hostUrl "searxng";
  };
}
