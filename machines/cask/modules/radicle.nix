# Web frontend for radicle-mirror: explorer, API, and search index.
{
  self,
  config,
  lib,
  pkgs,
  ...
}:
let
  radicle-httpd = self.packages.${pkgs.stdenv.hostPlatform.system}.radicle-httpd;
  addr = "127.0.0.1:8889";
  meiliUrl = "http://127.0.0.1:${toString config.services.meilisearch.listenPort}";
  mirrorStateDirectory = "/var/lib/radicle-mirror";
  sharedServiceConfig = {
    Restart = "on-failure";
    RestartSec = 5;
    DynamicUser = true;
    User = "radicle-mirror";
    StateDirectory = "radicle-mirror";
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    RestrictAddressFamilies = [
      "AF_INET"
      "AF_INET6"
      "AF_UNIX"
    ];
    RestrictNamespaces = true;
    LockPersonality = true;
    MemoryDenyWriteExecute = true;
    SystemCallArchitectures = "native";
    MemoryHigh = "512M";
    MemoryMax = "768M";
  };
in
{
  # The index is rebuilt from the mirror, so local snapshots only hold its churn.
  disko.devices.zpool.zroot.datasets."root/meilisearch" = {
    type = "zfs_fs";
    mountpoint = "/var/lib/private/meilisearch";
    options."com.sun:auto-snapshot" = "false";
  };
  clan.core.state.meilisearch.folders = [ "/var/lib/private/meilisearch" ];

  services.meilisearch = {
    enable = true;
    listenAddress = "127.0.0.1";
  };
  systemd.services.meilisearch.serviceConfig = {
    MemoryHigh = "1G";
    MemoryMax = "1536M";
  };

  systemd.services.radicle-search = {
    description = "Radicle mirror search indexer";
    wantedBy = [ "multi-user.target" ];
    after = [
      "radicle-mirror.service"
      "meilisearch.service"
    ];
    wants = [ "meilisearch.service" ];
    serviceConfig = sharedServiceConfig // {
      ExecStart = "${radicle-httpd}/bin/radicle-search";
      Environment = [
        "RAD_HOME=${mirrorStateDirectory}/rad"
        "RADICLE_SEARCH_MEILI_URL=${meiliUrl}"
      ];
    };
  };

  systemd.services.radicle-httpd = {
    description = "Radicle mirror HTTP gateway";
    wantedBy = [ "multi-user.target" ];
    after = [ "radicle-mirror.service" ];
    serviceConfig = sharedServiceConfig // {
      ExecStart = "${radicle-httpd}/bin/radicle-httpd --listen ${addr}";
      Environment = [
        "RAD_HOME=${mirrorStateDirectory}/rad"
        "RADICLE_SEARCH_URL=${meiliUrl}"
      ];
    };
  };
  services.nginx.virtualHosts."rad.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    mulatta.securityHeaders = "deny";
    root = lib.mkForce "${pkgs.radicle-explorer.withConfig {
      preferredSeeds = [
        {
          hostname = "rad.mulatta.io";
          port = 443;
          scheme = "https";
        }
      ];
    }}";

    locations."/" = {
      tryFiles = "$uri $uri/ /index.html";
      extraConfig = ''
        expires 1h;
      '';
    };

    locations."/api/" = {
      proxyPass = "http://${addr}";
      proxyWebsockets = true;
    };
  };
}
