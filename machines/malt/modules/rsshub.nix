{
  self,
  config,
  pkgs,
  ...
}:
{

  clan.core.vars.generators.rsshub-github = {
    files.env.secret = true;
    prompts.github-access-token = {
      description = "GitHub PAT for RSSHub GitHub GraphQL routes";
      type = "hidden";
    };
    script = ''
      printf 'GITHUB_ACCESS_TOKEN=%s\n' "$(cat "$prompts/github-access-token")" > "$out/env"
    '';
  };

  services.rsshub = {
    enable = true;
    package = self.packages.${pkgs.stdenv.hostPlatform.system}.rsshub;
    secretFiles = [ config.clan.core.vars.generators.rsshub-github.files.env.path ];
    redis.enable = true;
    settings = {
      # RSSHub listens on loopback unless LISTEN_INADDR_ANY is set.
      PORT = 1200;
    };
  };

  systemd.services.miniflux.wants = [ "rsshub.service" ];
  systemd.services.miniflux.after = [ "rsshub.service" ];
}
