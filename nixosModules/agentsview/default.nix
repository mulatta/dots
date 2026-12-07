{
  config,
  lib,
  options,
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
  mcpCredentialsDir = "/run/credentials/agentsview-mcp.service";

  urlHost = host: if lib.hasInfix ":" host then "[${host}]" else host;

  sessionDirs = import ./session-dirs.nix;
  machineKey = builtins.hashString "md5";
  listenType =
    (options.services.nginx.virtualHosts.type.nestedTypes.elemType.getSubOptions [ ]).listen.type;

  hostSources = lib.concatLists (
    lib.mapAttrsToList (
      host: _:
      lib.mapAttrsToList (dir: agent: {
        inherit agent;
        dir = "${inboxDir}/${host}/${dir}";
        machine = machineKey host;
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

  hardening = {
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

  worktreeRules = pkgs.writeText "agentsview-worktree-rules.json" (
    builtins.toJSON (
      lib.mapAttrs' (host: h: lib.nameValuePair (machineKey host) h.worktrees) (
        lib.filterAttrs (_: h: h.worktrees != null) cfg.hosts
      )
    )
  );

  syncWorktreeMappings = pkgs.writers.writePython3Bin "agentsview-worktree-mappings" {
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./worktree-mappings.py);

  managedSettings = pkgs.writeText "agentsview-managed.json" (
    builtins.toJSON (lib.filterAttrs (_: v: v != null) cfg.settings)
  );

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
          options.worktrees = mkOption {
            type = types.nullOr (types.strMatching "/.*");
            default = null;
            example = "/home/alice/.worktrees";
            description = ''
              Absolute path, as the host's sessions record it, under which the host keeps git
              worktrees as `<repo>/<branch>`. agentsview files a session there under `<repo>`.
            '';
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

    mcp = {
      enable = mkEnableOption "an MCP server over HTTP in front of the archive";

      port = mkOption {
        type = types.port;
        default = 8085;
        description = "Loopback port the MCP server listens on.";
      };

      listen = mkOption {
        type = listenType;
        default = [ ];
        example = [
          {
            addr = "[fd00::1]";
            port = 8085;
          }
        ];
        description = ''
          Addresses an nginx relay in front of the MCP server listens on, for clients on
          other machines. The MCP server itself stays on loopback.
        '';
      };

      allow = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Client addresses the MCP relay serves; it refuses every other.";
      };

      authTokenFile = mkOption {
        type = types.path;
        description = ''
          File holding the bearer token MCP clients present. It is separate from
          {option}`services.agentsview.authTokenFile`, so a client holding it reaches only
          the read-only MCP tools and not the rest of the API.
        '';
      };
    };

    relay = {
      enable = mkEnableOption ''
        an nginx relay that adds the API token, for a peer that authenticates users
        itself, such as an oauth2-proxy
      '';

      listen = mkOption {
        type = listenType;
        description = "Addresses the relay listens on, IPv6 in brackets.";
      };

      allow = mkOption {
        type = types.listOf types.str;
        description = "Peer addresses the relay serves; it refuses every other.";
      };

      authHeaderFile = mkOption {
        type = types.path;
        description = ''
          nginx include holding `proxy_set_header Authorization "Bearer <token>";` with
          the token of {option}`services.agentsview.authTokenFile`, readable by nginx.
        '';
      };
    };

    settings = mkOption {
      type = types.submodule {
        freeformType = format.type;
        options.public_url = mkOption {
          type = types.nullOr (types.strMatching "https?://[^/]+");
          default = null;
          example = "https://agentsview.example.com";
          description = ''
            Origin the web UI is served from, with no path or trailing slash. The relay
            compares it with the browser's Origin header byte for byte.
          '';
        };
      };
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
      {
        assertion = cfg.relay.enable -> cfg.settings.public_url != null;
        message = "services.agentsview.relay needs settings.public_url, the only origin it lets through.";
      }
      {
        assertion = cfg.mcp.enable -> cfg.authTokenFile != null;
        message = "services.agentsview.mcp needs services.agentsview.authTokenFile to reach the API.";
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
      }
      // hardening;
    };

    services.nginx = lib.mkMerge [
      # agentsview lets any origin through on a request that carries the token, and the
      # relay adds it to every request, so the relay checks the origin itself.
      (mkIf cfg.relay.enable {
        enable = true;
        # A request without Origin is not from a browser page and passes.
        appendHttpConfig = ''
          map $http_origin $agentsview_foreign_origin {
            default 1;
            "" 0;
            "${cfg.settings.public_url}" 0;
          }
        '';
        virtualHosts.agentsview-relay = {
          inherit (cfg.relay) listen;
          extraConfig = ''
            ${lib.concatMapStringsSep "\n" (a: "allow ${a};") cfg.relay.allow}
            deny all;
            if ($agentsview_foreign_origin) {
              return 403;
            }
          '';
          locations."/" = {
            proxyPass = "http://${urlHost cfg.host}:${toString cfg.port}";
            extraConfig = ''
              include ${cfg.relay.authHeaderFile};
              proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
              proxy_set_header X-Forwarded-Proto https;
              proxy_http_version 1.1;
              proxy_buffering off;
            '';
          };
        };
      })
      (mkIf (cfg.mcp.enable && cfg.mcp.listen != [ ]) {
        enable = true;
        virtualHosts.agentsview-mcp = {
          inherit (cfg.mcp) listen;
          extraConfig = ''
            ${lib.concatMapStringsSep "\n" (a: "allow ${a};") cfg.mcp.allow}
            deny all;
          '';
          locations."/" = {
            proxyPass = "http://127.0.0.1:${toString cfg.mcp.port}";
            # The MCP SDK refuses a non-loopback Host, so the upstream address stays the Host.
            recommendedProxySettings = false;
            extraConfig = ''
              proxy_http_version 1.1;
              proxy_buffering off;
              proxy_read_timeout 1h;
            '';
          };
        };
      })
    ];

    # Rules live in the archive per machine; config.toml rules reach only local sessions.
    systemd.services.agentsview-worktree-mappings = mkIf (cfg.hosts != { }) {
      description = "Keep one agentsview worktree rule per pushing host";
      wantedBy = [ "multi-user.target" ];
      requires = [ "agentsview.service" ];
      after = [ "agentsview.service" ];
      environment = lib.optionalAttrs (cfg.authTokenFile != null) {
        AGENTSVIEW_TOKEN_FILE = "/run/credentials/agentsview-worktree-mappings.service/auth-token";
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = lib.escapeShellArgs [
          (lib.getExe syncWorktreeMappings)
          "--url"
          "http://${urlHost cfg.host}:${toString cfg.port}"
          "--rules"
          worktreeRules
        ];
        DynamicUser = true;
        LoadCredential = optional (cfg.authTokenFile != null) "auth-token:${cfg.authTokenFile}";
      }
      // hardening;
    };

    systemd.services.agentsview-mcp = mkIf cfg.mcp.enable {
      description = "agentsview MCP server";
      wantedBy = [ "multi-user.target" ];
      requires = [ "agentsview.service" ];
      after = [ "agentsview.service" ];
      environment = {
        AGENTSVIEW_DATA_DIR = "/var/lib/agentsview-mcp";
        HOME = "/var/lib/agentsview-mcp";
        # Deployment variables, including the token file, are read only in this mode.
        AGENTSVIEW_MODE = "serve";
        AGENTSVIEW_REQUIRE_AUTH = "true";
        AGENTSVIEW_AUTH_TOKEN_FILE = "${mcpCredentialsDir}/mcp-token";
        AGENTSVIEW_DISABLE_UPDATE_CHECK = "1";
      };
      serviceConfig = {
        ExecStart = lib.escapeShellArgs [
          (lib.getExe cfg.package)
          "mcp"
          "--http"
          "127.0.0.1:${toString cfg.mcp.port}"
          "--server"
          "http://${urlHost cfg.host}:${toString cfg.port}"
          "--server-token-file"
          "${mcpCredentialsDir}/auth-token"
        ];
        DynamicUser = true;
        StateDirectory = "agentsview-mcp";
        StateDirectoryMode = "0700";
        LoadCredential = [
          "auth-token:${cfg.authTokenFile}"
          "mcp-token:${cfg.mcp.authTokenFile}"
        ];
        Restart = "on-failure";
        RestartSec = 5;
      }
      // hardening;
    };
  };
}
