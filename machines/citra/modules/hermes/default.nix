{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  aiPkgs = self.inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  hermes-agent = aiPkgs.hermes-agent.override {
    extras = [
      "mcp"
      "messaging"
    ];
  };
  # Hermes installs plugin dependencies only into venvs it manages, and a Nix install has none.
  package = hermes-agent.withPythonPackages (_: pythonPackages);
  pythonPackages = lib.concatMap (plugin: plugin.pythonPackages or [ ]) (
    lib.attrValues pluginCatalog
  );

  stateDir = "/var/lib/hermes";
  hermesHome = "${stateDir}/.hermes";

  users = {
    users.hermes = {
      isSystemUser = true;
      group = "hermes";
      uid = 2001;
      home = stateDir;
    };
    groups.hermes.gid = 2001;
  };

  vars = config.clan.core.vars.generators;
  hostUrl = name: "http://${lib.head config.systemd.sockets."hermes-proxy-${name}".listenStreams}";
  yaml = pkgs.formats.yaml { };
  toEnvFile = lib.generators.toKeyValue { };

  global = import ./global.nix {
    inherit
      config
      lib
      stateDir
      hostUrl
      ;
  };
  mcpCatalog = import ./mcp.nix { inherit vars hostUrl; };
  pluginCatalog = import ./plugins.nix {
    inherit
      lib
      vars
      hostUrl
      aiPkgs
      hermes-agent
      ;
    puppetroidPkgs = self.inputs.puppetroid.packages.${pkgs.stdenv.hostPlatform.system};
  };

  profiles = lib.genAttrs [ "noa" "phone" ] (
    name: compose name (import (./profiles + "/${name}.nix") { inherit lib vars hostUrl; })
  );

  compose =
    name:
    {
      mcp ? [ ],
      plugins ? [ ],
      settings ? { },
      environment ? { },
      secrets ? { },
      source ? null,
      persona ? null,
    }:
    let
      servers = lib.getAttrs mcp mcpCatalog;
      tokenServers = lib.filterAttrs (_: server: server ? token) servers;
      tokenName = server: "MCP_${lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] server)}_TOKEN";
      selected = lib.getAttrs plugins pluginCatalog;
      memoryProviders = lib.filterAttrs (_: plugin: plugin.isMemoryProvider or false) selected;
      otherPlugins = removeAttrs selected (lib.attrNames memoryProviders);
    in
    {
      sourceDir = if source == null then null else "${cloneDir source.url}/${source.path}";
      inherit source persona;
      # Hermes keeps its default profile in its home itself and every other one below profiles/.
      home = if name == "noa" then hermesHome else "${hermesHome}/profiles/${name}";
      plugins = selected;
      settings = lib.foldl' lib.recursiveUpdate { } (
        [
          {
            terminal.cwd = "${stateDir}/workspace";
            mcp_servers = lib.mapAttrs (
              server:
              { settings, ... }@entry:
              settings
              // lib.optionalAttrs (entry ? token) {
                headers.Authorization = "Bearer \${${tokenName server}}";
              }
            ) servers;
            command_allowlist = lib.concatLists (
              lib.mapAttrsToList (server: entry: map (tool: "mcp:${server}/${tool}") (entry.allow or [ ])) servers
            );
          }
          (lib.mapAttrs' (provider: _: lib.nameValuePair "memory" { inherit provider; }) memoryProviders)
          (lib.optionalAttrs (source != null) {
            skills.create_dir = "${cloneDir source.url}/${source.path}/skills";
          })
          (lib.optionalAttrs (otherPlugins != { }) { plugins.enabled = lib.attrNames otherPlugins; })
        ]
        ++ lib.mapAttrsToList (_: plugin: plugin.settings or { }) selected
        ++ [ settings ]
      );
      environment =
        lib.concatMapAttrs (_: plugin: (plugin.environment or (_: { })) name) selected // environment;
      secrets =
        lib.mapAttrs' (server: entry: lib.nameValuePair (tokenName server) entry.token) tokenServers
        // lib.concatMapAttrs (_: plugin: plugin.secrets or { }) selected
        // secrets;
    };

  cloneDir = url: "${stateDir}/sources/${lib.strings.sanitizeDerivationName url}";
  sourced = lib.filterAttrs (_: profile: profile.source != null) profiles;
  sourceUrls = lib.unique (lib.mapAttrsToList (_: profile: profile.source.url) sourced);
  sourceKey = "hermes-sources.ssh-key";

  credentials =
    lib.concatMapAttrs (
      name: profile: lib.mapAttrs' (env: lib.nameValuePair "${name}.${env}") profile.secrets
    ) profiles
    // lib.optionalAttrs (sourced != { }) { ${sourceKey} = vars.hermes-sources.files.ssh-key; };

  restartUnits = [ "container@hermes.service" ];

  pluginLink =
    name: source:
    pkgs.runCommand "hermes-plugin-${name}" { } ''
      ls ${source}/plugin.yaml
      ln -s ${source} $out
    '';

  prompt = description: {
    inherit description;
    type = "hidden";
    persist = true;
  };

  hardening = {
    User = "hermes";
    Group = "hermes";
    CapabilityBoundingSet = "";
    LockPersonality = true;
    PrivateDevices = true;
    ProtectClock = true;
    ProtectControlGroups = true;
    ProtectHostname = true;
    ProtectKernelModules = true;
    ProtectKernelTunables = true;
    RestrictSUIDSGID = true;
  };

  agentService = description: args: {
    inherit description;
    wantedBy = [ "hermes.target" ];
    requires = [ "hermes-env.service" ];
    after = [
      "hermes-env.service"
      "hermes-sources.service"
      "network-online.target"
    ];
    wants = [ "network-online.target" ];
    partOf = [ "hermes-env.service" ];
    path = [ "/run/current-system/sw" ];
    environment = {
      HOME = stateDir;
      HERMES_HOME = hermesHome;
      TZ = config.containers.hermes.config.time.timeZone;
    };
    serviceConfig = hardening // {
      WorkingDirectory = stateDir;
      Restart = "on-failure";
      RestartSec = 30;
      ExecStart = "${lib.getExe package} ${args}";
    };
  };
in
{
  imports = [
    ./webapp.nix
    ./network.nix
    ./voice.nix
  ];

  clan.core.vars.generators = {
    hermes-discord = {
      prompts.bot-token = prompt "Discord bot token for Hermes";
      files.bot-token = { inherit restartUnits; };
    };
    hermes-sparkyfitness = {
      prompts.api-key = prompt "SparkyFitness ordinary-user API key for Hermes MCP";
      files.api-key = { inherit restartUnits; };
    };
    hindsight.files.api-key = { inherit restartUnits; };
    youtube-mcp.files.token = { inherit restartUnits; };
    hermes-kakaotalk-admin = {
      prompts.sender-keys = prompt "The owner's KakaoTalk sender key, from `chats senders` on pint";
      files.sender-keys = { inherit restartUnits; };
    };
    hermes-sources = lib.mkIf (sourced != { }) {
      files.ssh-key = { inherit restartUnits; };
      files."ssh-key.pub".secret = false;
      runtimeInputs = [ pkgs.openssh ];
      script = ''
        ssh-keygen -q -t ed25519 -N "" -C hermes-sources -f "$out/ssh-key"
      '';
    };
  }
  //
    lib.genAttrs
      [ "agentgateway-client-seungwon" "puppetroid-client-hermes" "puppetroid-client-hermes-screen" ]
      (_: {
        share = true;
        files.token = {
          secret = true;
          inherit restartUnits;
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
      });

  assertions = lib.mapAttrsToList (name: file: {
    assertion = lib.all (unit: lib.elem unit file.restartUnits) restartUnits;
    message = "The secret of ${name} must restart Hermes' container, which reads it only at its start.";
  }) credentials;

  inherit users;
  systemd.tmpfiles.rules = [ "d ${stateDir} 0750 hermes hermes -" ];

  # The host configures its side of the link only after the container has booted.
  systemd.services.hermes-start = {
    description = "Start Hermes once its container has a network";
    wantedBy = [ "container@hermes.service" ];
    bindsTo = [ "container@hermes.service" ];
    after = [ "container@hermes.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${config.systemd.package}/bin/systemctl --machine=hermes start --no-block hermes.target";
    };
  };

  containers.hermes = {
    autoStart = true;
    privateNetwork = true;
    hostAddress = "10.90.0.1";
    localAddress = "10.90.0.2";
    bindMounts.${stateDir} = {
      hostPath = stateDir;
      isReadOnly = false;
    };

    extraFlags = lib.mapAttrsToList (name: file: "--load-credential=${name}:${file.path}") credentials;

    config = {
      imports = [ ../agent-container.nix ];

      system.stateVersion = "25.05";
      time.timeZone = "Asia/Seoul";
      networking.nameservers = [ config.containers.hermes.hostAddress ];
      # The host resolv.conf points at its own stub, unreachable from this namespace.
      networking.useHostResolvConf = false;

      assertions = [
        {
          assertion = aiPkgs.hindsight-client.pythonModule == hermes-agent.unwrapped.python;
          message = "hindsight-client must be built with Hermes' Python interpreter.";
        }
      ];

      inherit users;
      # Hermes runs commands in a login shell, where NixOS' /etc/profile resets PATH.
      environment.systemPackages = [
        package
        aiPkgs.agent-browser
      ];

      systemd.tmpfiles.rules = [
        "d ${stateDir}/workspace 0750 hermes hermes -"
        "d ${hermesHome}/profiles 0750 hermes hermes -"
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (
          name:
          {
            home,
            settings,
            plugins,
            persona,
            ...
          }:
          [
            "d ${home} 0750 hermes hermes -"
            "f ${home}/.no-bundled-skills 0640 hermes hermes -"
            "L+ ${home}/config.yaml - - - - ${yaml.generate "hermes-${name}.yaml" settings}"
            "L+ ${home}/.env - - - - /run/hermes/${name}.env"
            "d ${home}/plugins 0750 hermes hermes -"
          ]
          ++ lib.optional (
            persona != null
          ) "L+ ${home}/SOUL.md - - - - ${pkgs.writeText "hermes-${name}-soul.md" persona}"
          ++ lib.mapAttrsToList (
            plugin: { source, ... }: "L+ ${home}/plugins/${plugin} - - - - ${pluginLink plugin source}"
          ) plugins
        ) profiles
      );

      environment.etc."hermes/config.yaml".source = yaml.generate "hermes-global.yaml" (
        lib.recursiveUpdate global.settings (
          # Unset, Hermes writes its own choice into the default profile's config.yaml.
          lib.optionalAttrs (lib.length (lib.attrNames profiles) > 1) { gateway.multiplex_profiles = true; }
        )
      );
      environment.etc."hermes/.env".text = toEnvFile global.environment;

      systemd.targets.hermes.description = "Hermes and its git sources";

      systemd.services = {
        hermes-env = {
          description = "Environment files of the Hermes profiles";
          serviceConfig = hardening // {
            Type = "oneshot";
            RemainAfterExit = true;
            RuntimeDirectory = "hermes";
            RuntimeDirectoryMode = "0700";
            ImportCredential = lib.attrNames credentials;
            ExecStart = pkgs.writeShellScript "hermes-env" ''
              set -euo pipefail
              umask 077
              ${lib.concatMapAttrsStringSep "" (name: profile: ''
                {
                  cat ${pkgs.writeText "hermes-${name}.env" (toEnvFile profile.environment)}
                  ${lib.concatMapStringsSep "\n" (env: ''
                    # An assignment, unlike a printf argument, fails on a missing credential.
                    value=$(< "$CREDENTIALS_DIRECTORY/${name}.${env}")
                    printf '%s=%s\n' ${env} "$value"
                  '') (lib.attrNames profile.secrets)}
                } > /run/hermes/${name}.env
              '') profiles}
              # Hermes serves every folder below profiles/, so one that is no longer declared would
              # keep running with its last settings.
              for home in ${hermesHome}/profiles/*/; do
                [ -d "$home" ] || continue
                case " ${toString (lib.attrNames profiles)} " in
                  *" $(basename "$home") "*) rm -f "$home/gateway.parked" ;;
                  *) touch "$home/gateway.parked" ;;
                esac
              done
              ${lib.optionalString (sourced != { }) ''
                cat "$CREDENTIALS_DIRECTORY/${sourceKey}" > /run/hermes/ssh-key
              ''}
            '';
          };
        };

        hermes-sources = lib.mkIf (sourced != { }) {
          description = "Git sources of the Hermes profiles";
          wantedBy = [ "hermes.target" ];
          requires = [ "hermes-env.service" ];
          after = [
            "hermes-env.service"
            "network-online.target"
          ];
          wants = [ "network-online.target" ];
          path = [
            pkgs.git
            pkgs.openssh
          ];
          environment = {
            HOME = stateDir;
            GIT_TERMINAL_PROMPT = "0";
          };
          serviceConfig = hardening // {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = pkgs.writeShellScript "hermes-sources" ''
              set -euo pipefail
              ${lib.concatMapStrings (url: ''
                if [ ! -e ${cloneDir url}/.git ]; then
                  git clone \
                    -c core.sshCommand="ssh -i /run/hermes/ssh-key -o StrictHostKeyChecking=accept-new" \
                    -c user.name=hermes -c user.email=hermes@localhost \
                    -- ${lib.escapeShellArg url} ${cloneDir url}
                fi
              '') sourceUrls}
              ${lib.concatMapAttrsStringSep "" (_: { home, sourceDir, ... }: ''
                ls ${sourceDir}/SOUL.md
                if [ -e ${home}/SOUL.md ] && [ ! -L ${home}/SOUL.md ]; then
                  echo "${home}/SOUL.md is not in git yet. Move it to ${sourceDir}." >&2
                  exit 1
                fi
                ln -sfn ${sourceDir}/SOUL.md ${home}/SOUL.md
              '') sourced}
            '';
          };
        };

        hermes-gateway = agentService "Hermes Agent messaging gateway" "gateway run";
      };
    };
  };
}
