{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    optional
    types
    ;

  cfg = config.services.agentsview;
  format = pkgs.formats.toml { };

  stateDir = "/var/lib/agentsview";
  inboxDir = "/var/lib/agentsview-inbox";
  credentialsDir = "/run/credentials/agentsview.service";

  # Upstream's default session roots, relative to the pushing user's home.
  sessionDirs = {
    ".claude/projects" = "claude";
    ".codex/sessions" = "codex";
    ".codex/archived_sessions" = "codex";
    ".pi/agent/sessions" = "pi";
  };

  hostSources = lib.concatLists (
    lib.mapAttrsToList (
      host: _:
      lib.mapAttrsToList (dir: agent: {
        inherit agent;
        dir = "${inboxDir}/${host}/${dir}";
        machine = builtins.hashString "md5" host;
      }) sessionDirs
    ) cfg.hosts
  );

  # systemd-tmpfiles creates missing parents as root, where rsync could not write.
  ancestors =
    path:
    let
      parts = lib.splitString "/" path;
    in
    lib.genList (i: lib.concatStringsSep "/" (lib.take (i + 1) parts)) (lib.length parts);

  inboxDirs = lib.optionals (cfg.hosts != { }) (
    [ inboxDir ]
    ++ map (dir: "${inboxDir}/${dir}") (
      lib.unique (
        lib.concatMap (host: lib.concatMap (dir: ancestors "${host}/${dir}") (lib.attrNames sessionDirs)) (
          lib.attrNames cfg.hosts
        )
      )
    )
  );

  inboxDirRule = {
    d = {
      user = "agentsview-inbox";
      group = "agentsview";
      mode = "2750";
    };
  };

  managedSettings = pkgs.writeText "agentsview-managed.json" (builtins.toJSON cfg.settings);

  # agentsview writes config.toml itself (cursor_secret, Settings page), so managed keys
  # are merged over the existing file instead of replacing it.
  mergeConfig = pkgs.writeShellApplication {
    name = "agentsview-merge-config";
    runtimeInputs = [
      pkgs.jq
      pkgs.remarshal
    ];
    text = ''
      target=${stateDir}/config.toml
      current='{}'
      if [ -s "$target" ]; then
        current=$(remarshal -f toml -t json "$target")
      fi
      jq --argjson current "$current" '$current * .' ${managedSettings} \
        | remarshal -f json -t toml -o "$target.tmp"
      mv "$target.tmp" "$target"
    '';
  };
in
{
  options.services.agentsview = {
    enable = mkEnableOption "agentsview, a session archive and web UI for coding agents";

    package = mkOption {
      type = types.package;
      default = self.inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.agentsview.override {
        withCjk = true;
      };
      defaultText = lib.literalExpression "inputs.llm-agents.packages.\${system}.agentsview.override { withCjk = true; }";
      description = "agentsview package to run. The default adds CJK character search.";
    };

    host = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Address the web UI and API listen on.";
    };

    port = mkOption {
      type = types.port;
      default = 8080;
      description = "Port the web UI and API listen on.";
    };

    authTokenFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = ''
        File holding the bearer token for the API. Setting it enables `require_auth`.
        Required when {option}`services.agentsview.host` is not loopback.
      '';
    };

    hosts = mkOption {
      type = types.attrsOf (
        types.submodule {
          options.publicKey = mkOption {
            type = types.str;
            description = "SSH public key the host pushes its sessions with.";
          };
        }
      );
      default = { };
      example = lib.literalExpression ''
        {
          psi.publicKey = "ssh-ed25519 AAAA... agentsview-push@psi";
        }
      '';
      description = ''
        Machines that push their session directories here over SSH as `agentsview-inbox`.
        Each key may only write below `${inboxDir}/<name>`, which is read as that
        machine's sessions.
      '';
    };

    settings = mkOption {
      inherit (format) type;
      default = { };
      description = ''
        Keys merged into `config.toml` on every start. Keys set here win over Settings
        page edits; other keys, including generated secrets, are kept.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion =
          lib.elem cfg.host [
            "127.0.0.1"
            "::1"
            "localhost"
          ]
          || cfg.authTokenFile != null;
        message = "services.agentsview.authTokenFile is required when host is not loopback.";
      }
    ];

    services.agentsview.settings.session_sources = hostSources;

    users.users.agentsview = {
      isSystemUser = true;
      group = "agentsview";
      home = stateDir;
    };
    users.groups.agentsview = { };

    users.users.agentsview-inbox = mkIf (cfg.hosts != { }) {
      isSystemUser = true;
      group = "agentsview";
      home = "/var/empty";
      # sshd runs the forced command through the login shell.
      shell = pkgs.bashInteractive;
      openssh.authorizedKeys.keys = lib.mapAttrsToList (
        host: h: ''restrict,command="${pkgs.rrsync}/bin/rrsync -wo ${inboxDir}/${host}" ${h.publicKey}''
      ) cfg.hosts;
    };

    systemd.tmpfiles.settings.agentsview-inbox = lib.genAttrs inboxDirs (_: inboxDirRule);

    systemd.services.agentsview = {
      description = "agentsview";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = {
        AGENTSVIEW_DATA_DIR = stateDir;
        HOME = stateDir;
        # Deployment variables, including the token file, are read only in this mode.
        AGENTSVIEW_MODE = "serve";
        AGENTSVIEW_NO_BROWSER = "true";
        AGENTSVIEW_DISABLE_UPDATE_CHECK = "1";
      }
      // lib.optionalAttrs (cfg.authTokenFile != null) {
        AGENTSVIEW_REQUIRE_AUTH = "true";
        AGENTSVIEW_AUTH_TOKEN_FILE = "${credentialsDir}/auth-token";
      };
      serviceConfig = {
        ExecStartPre = lib.getExe mergeConfig;
        ExecStart = lib.escapeShellArgs [
          (lib.getExe cfg.package)
          "serve"
          "--host"
          cfg.host
          "--port"
          (toString cfg.port)
        ];
        User = "agentsview";
        Group = "agentsview";
        StateDirectory = "agentsview";
        StateDirectoryMode = "0700";
        LoadCredential = optional (cfg.authTokenFile != null) "auth-token:${cfg.authTokenFile}";
        Restart = "on-failure";
        RestartSec = 5;

        CapabilityBoundingSet = "";
        LockPersonality = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        UMask = "0077";
      };
    };
  };
}
