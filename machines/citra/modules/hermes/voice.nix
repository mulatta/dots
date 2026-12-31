{
  self,
  config,
  pkgs,
  ...
}:
let
  pint = self.nixosConfigurations.pint.config;
  agentgateway = "http://psi.n:8100";
  directory = "/run/puppetroid-voice";
in
{
  imports = [ self.inputs.puppetroid.nixosModules.default ];

  clan.core.vars.generators.puppetroid-client-voice = {
    share = true;
    files.token = {
      secret = true;
      restartUnits = [ "puppetroid-voice.service" ];
    };
    files.hash.secret = false;
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssl
    ];
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/token"
      printf 'sha256:%s' "$(sha256sum < "$out/token" | cut -d ' ' -f 1)" > "$out/hash"
    '';
  };

  puppetroid.voice = {
    enable = true;
    calls = "http://${pint.networking.naru.ipv4}:${toString pint.mulatta.reach.puppetroid-calls.port}";
    tokenFile = config.clan.core.vars.generators.puppetroid-client-voice.files.token.path;
    group = "hermes";
    openai.stt = agentgateway;
    openai.tts = agentgateway;
  };

  containers.hermes.bindMounts.${directory}.hostPath = directory;
}
