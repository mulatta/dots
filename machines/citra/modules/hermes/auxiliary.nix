{ lib, ... }:
let
  luna = effort: {
    provider = "openai-codex";
    name = "gpt-6-luna";
    reasoningEffort = effort;
  };
in
{
  containers.hermes.config.services.hermes.profileDefaults = {
    auxiliary.tasks =
      lib.genAttrs [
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
      ] (_: luna "low")
      // {
        # Hermes gives memory_query_rewrite 8 seconds, which leaves no room for thinking.
        memory_query_rewrite = luna "none";
      };
  };
}
