{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  pg = config.services.postgresql;
  cask = self.nixosConfigurations.cask.config.networking.naru;
  stateDir = "/var/lib/hindsight";
  hindsightId = 2002;
  apiPort = 8890;
  cpPort = 9999;
  relayPort = 9121;
  secrets = config.clan.core.vars.generators.hindsight.files;

  aiPkgs = self.inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  # The local embeddings and reranker need this extra, which llm-agents.nix leaves out of its default build.
  hindsight = aiPkgs.hindsight.overridePythonAttrs (old: {
    dependencies = old.dependencies ++ old.optional-dependencies.local-ml;
  });

  extensions = [
    "vector"
    "pgroonga"
  ];
  # Neither extension is trusted, and pgroonga needs ALTER EXTENSION UPDATE after each bump.
  setupSql = pkgs.writeText "hindsight-pg-setup.sql" ''
    ${lib.concatMapStringsSep "\n" (ext: ''CREATE EXTENSION IF NOT EXISTS "${ext}";'') extensions}
    ${lib.concatMapStringsSep "\n" (ext: ''ALTER EXTENSION "${ext}" UPDATE;'') extensions}
  '';
in
{
  services.postgresql = {
    extensions = ps: [
      ps.pgvector
      ps.pgroonga
    ];
    ensureDatabases = [ "hindsight" ];
    ensureUsers = [
      {
        name = "hindsight";
        ensureDBOwnership = true;
      }
    ];
  };

  systemd.services.postgresql-setup.serviceConfig.ExecStartPost = [
    "${lib.getExe' pg.package "psql"} -d hindsight -v ON_ERROR_STOP=1 -f ${setupSql}"
  ];

  users.users.hindsight = {
    isSystemUser = true;
    group = "hindsight";
    uid = hindsightId;
    home = stateDir;
  };
  users.groups.hindsight.gid = hindsightId;

  # Codex refresh tokens rotate on use, so Hindsight keeps its own login apart from Hermes.
  # sudo's secure_path hides codex: sudo -u hindsight CODEX_HOME=/var/lib/hindsight/codex "$(which codex)" login --device-auth
  systemd.tmpfiles.rules = [
    "d ${stateDir} 0750 hindsight hindsight -"
    "d ${stateDir}/codex 0700 hindsight hindsight -"
    "d ${stateDir}/huggingface 0750 hindsight hindsight -"
  ];

  clan.core.vars.generators.hindsight = {
    files.api-key.secret = true;
    files."api.env" = {
      secret = true;
      restartUnits = [ "hindsight-api.service" ];
    };
    files."cp.env" = {
      secret = true;
      restartUnits = [ "hindsight-cp.service" ];
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      key=$(openssl rand -hex 32)
      printf '%s' "$key" > "$out/api-key"
      printf 'HINDSIGHT_API_TENANT_API_KEY=%s\n' "$key" > "$out/api.env"
      printf 'HINDSIGHT_CP_DATAPLANE_API_KEY=%s\n' "$key" > "$out/cp.env"
    '';
  };

  systemd.services.hindsight-api = {
    description = "Hindsight memory API";
    wantedBy = [ "multi-user.target" ];
    requires = [ "postgresql-setup.service" ];
    after = [
      "postgresql-setup.service"
      "network-online.target"
    ];
    wants = [ "network-online.target" ];
    environment = {
      HINDSIGHT_API_HOST = "127.0.0.1";
      HINDSIGHT_API_PORT = toString apiPort;
      HINDSIGHT_API_DATABASE_URL = "postgresql://hindsight@/hindsight?host=/run/postgresql";
      HINDSIGHT_API_TENANT_EXTENSION = "hindsight_api.extensions.builtin.tenant:ApiKeyTenantExtension";
      HINDSIGHT_API_TEXT_SEARCH_EXTENSION = "pgroonga";
      # Hindsight's English-only default models bury Korean candidates (#5172).
      HINDSIGHT_API_EMBEDDINGS_PROVIDER = "local";
      HINDSIGHT_API_EMBEDDINGS_LOCAL_MODEL = "nlpai-lab/KURE-v1";
      HINDSIGHT_API_RERANKER_PROVIDER = "local";
      HINDSIGHT_API_RERANKER_LOCAL_MODEL = "BAAI/bge-reranker-v2-m3";
      # The default 300 pairs take minutes on CPU.
      HINDSIGHT_API_RERANKER_MAX_CANDIDATES = "50";
      HINDSIGHT_API_LLM_PROVIDER = "openai-codex";
      HINDSIGHT_API_LLM_MODEL = "gpt-6-luna";
      HINDSIGHT_API_LLM_REASONING_EFFORT = "low";
      # Low-effort Luna ignores the keep-the-input-language rule and drifts into Hindi.
      HINDSIGHT_API_LLM_OUTPUT_LANGUAGE = "Korean";
      CODEX_HOME = "${stateDir}/codex";
      HINDSIGHT_API_RETAIN_LLM_MAX_CONCURRENT = "4";
      HOME = stateDir;
      HF_HOME = "${stateDir}/huggingface";
    };
    serviceConfig = {
      ExecStart = lib.getExe hindsight;
      EnvironmentFile = secrets."api.env".path;
      User = "hindsight";
      Group = "hindsight";
      WorkingDirectory = stateDir;
      NoNewPrivileges = true;
      Restart = "on-failure";
    };
  };

  systemd.services.hindsight-cp = {
    description = "Hindsight control plane";
    wantedBy = [ "multi-user.target" ];
    requires = [ "hindsight-api.service" ];
    after = [ "hindsight-api.service" ];
    environment = {
      HOSTNAME = "127.0.0.1";
      PORT = toString cpPort;
      HINDSIGHT_CP_DATAPLANE_API_URL = "http://127.0.0.1:${toString apiPort}";
    };
    serviceConfig = {
      ExecStart = lib.getExe aiPkgs.hindsight-control-plane;
      EnvironmentFile = secrets."cp.env".path;
      DynamicUser = true;
      NoNewPrivileges = true;
      Restart = "on-failure";
    };
  };

  services.nginx.enable = true;
  services.nginx.virtualHosts."hindsight.mulatta.io" = {
    listen = [
      {
        addr = config.networking.naru.ipv4;
        port = relayPort;
      }
      {
        addr = "[${config.networking.naru.ipv6}]";
        port = relayPort;
      }
    ];
    extraConfig = ''
      allow ${cask.ipv4};
      allow ${cask.ipv6};
      deny all;
    '';
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString cpPort}";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_set_header X-Forwarded-Proto https;
        client_max_body_size 100M;
      '';
    };
  };

  mulatta.reach.hindsight = {
    port = relayPort;
    from = [ config.mulatta.gateway ];
  };
}
