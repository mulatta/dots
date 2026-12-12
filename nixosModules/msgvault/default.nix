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
    types
    ;

  cfg = config.services.msgvault;
  stateDir = "/var/lib/msgvault";
  upstream = "http://127.0.0.1:${toString cfg.port}";

  listenType =
    (options.services.nginx.virtualHosts.type.nestedTypes.elemType.getSubOptions [ ]).listen.type;

  allowOnly = addresses: ''
    ${lib.concatMapStringsSep "\n" (a: "allow ${a};") addresses}
    deny all;
  '';

  proxyLocation = extraConfig: {
    proxyPass = upstream;
    extraConfig = ''
      ${extraConfig}
      proxy_http_version 1.1;
      proxy_buffering off;
      proxy_read_timeout 1h;
    '';
  };
in
{
  options.services.msgvault = {
    enable = mkEnableOption "msgvault, a local archive and search for mail and chat";

    package = mkOption {
      type = types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.msgvault;
      defaultText = lib.literalExpression "self.packages.\${system}.msgvault";
      description = "msgvault package to run.";
    };

    port = mkOption {
      type = types.port;
      default = 8093;
      description = "Loopback port the daemon serves its API, MCP and web UI on.";
    };

    apiKeyFile = mkOption {
      type = types.path;
      description = ''
        File holding the owner API key. Every request needs it, loopback ones included,
        and it grants the whole archive.
      '';
    };

    api = {
      listen = mkOption {
        type = listenType;
        default = [ ];
        example = [
          {
            addr = "[fd00::1]";
            port = 8094;
          }
        ];
        description = ''
          Addresses an nginx proxy listens on for clients on other machines that present
          the API key themselves: the remote CLI, the import API and `/mcp`.
        '';
      };

      allow = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Client addresses the API proxy serves; it refuses every other.";
      };
    };

    relay = {
      enable = mkEnableOption ''
        an nginx relay that adds the API key, for a peer that authenticates users
        itself, such as an oauth2-proxy
      '';

      origin = mkOption {
        type = types.strMatching "https?://[^/]+";
        example = "https://msgvault.example.com";
        description = ''
          Origin the web UI is served from, with no path or trailing slash. The relay
          refuses a browser request from any other origin.
        '';
      };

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
          nginx include holding `proxy_set_header Authorization "Bearer <key>";` with
          the key of {option}`services.msgvault.apiKeyFile`, readable by nginx.
        '';
      };
    };
  };

  config = mkIf cfg.enable {
    users.users.msgvault = {
      isSystemUser = true;
      group = "msgvault";
      home = stateDir;
    };
    users.groups.msgvault = { };

    systemd.services.msgvault = {
      description = "msgvault";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = {
        HOME = stateDir;
        MSGVAULT_HOME = stateDir;
        MSGVAULT_BIND_ADDR = "127.0.0.1";
        MSGVAULT_API_PORT = toString cfg.port;
        MSGVAULT_API_KEY_FILE = "/run/msgvault/api-key";
      };
      serviceConfig = {
        # msgvault takes a key file only if it owns it with mode 0400 or 0600.
        ExecStartPre = "${pkgs.coreutils}/bin/install -m 0400 %d/api-key /run/msgvault/api-key";
        ExecStart = "${lib.getExe cfg.package} serve";
        User = "msgvault";
        Group = "msgvault";
        StateDirectory = "msgvault";
        StateDirectoryMode = "0700";
        RuntimeDirectory = "msgvault";
        RuntimeDirectoryMode = "0700";
        LoadCredential = [ "api-key:${cfg.apiKeyFile}" ];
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

    services.nginx = lib.mkMerge [
      (mkIf (cfg.api.listen != [ ]) {
        enable = true;
        virtualHosts.msgvault-api = {
          inherit (cfg.api) listen;
          extraConfig = allowOnly cfg.api.allow;
          locations."/" = proxyLocation "";
        };
      })
      # The key the relay adds makes every request the owner's, so the relay checks the
      # origin itself; msgvault checks it only for keyless loopback requests.
      (mkIf cfg.relay.enable {
        enable = true;
        appendHttpConfig = ''
          map $http_origin $msgvault_foreign_origin {
            default 1;
            "" 0;
            "${cfg.relay.origin}" 0;
          }
        '';
        virtualHosts.msgvault-relay = {
          inherit (cfg.relay) listen;
          extraConfig = ''
            ${allowOnly cfg.relay.allow}
            if ($msgvault_foreign_origin) {
              return 403;
            }
          '';
          locations."/" = proxyLocation ''
            include ${cfg.relay.authHeaderFile};
            proxy_set_header X-Forwarded-Proto https;
          '';
        };
      })
    ];
  };
}
