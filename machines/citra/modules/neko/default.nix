{
  config,
  lib,
  pkgs,
  ...
}:
let
  ports = {
    ui = {
      host = 8082;
      container = 8080;
    };
    media = 59000;
    cdp = {
      host = 9222;
      chromium = 9222;
      relay = 9223;
    };
  };

  state = "/var/lib/neko";
  profile = "/var/lib/neko/chrome-profile";
  staging = "/var/cache/neko/staging";
  downloads = "${staging}/downloads";
  uploads = "${staging}/uploads";

  inherit (config.networking) naru;
  # Published ports are forwarded, which skips the input firewall, so a mesh port goes through a host relay.
  uiAddresses = [
    naru.ipv4
    "[${naru.ipv6}]"
  ];
  naruRelay = addresses: port: {
    socket = {
      wantedBy = [ "sockets.target" ];
      listenStreams = map (address: "${address}:${toString port}") addresses;
      socketConfig.FreeBind = true;
    };
    service.serviceConfig = {
      ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd 127.0.0.1:${toString port}";
      DynamicUser = true;
      PrivateTmp = true;
    };
  };

  network = {
    name = "neko";
    interface = "neko0";
    id = "6e656b6f00000000000000000000000000000000000000000000000000000000";
    ipv4 = {
      subnet = "10.89.0.0/24";
      gateway = "10.89.0.1";
    };
    ipv6 = {
      subnet = "fd89:6e65:6b6f::/64";
      gateway = "fd89:6e65:6b6f::1";
    };
  };

  # The digest keeps a re-pushed tag from changing the browser under its saved profile.
  image = "ghcr.io/m1k1o/neko/chromium:3.2.0@sha256:270face8b8111e639744fb7bcdbbf0deed227900bb89d58b2f8adfc12af8c41e";

  podmanNetworkConfig = (pkgs.formats.json { }).generate "neko-podman-network.json" {
    name = network.name;
    inherit (network) id;
    driver = "bridge";
    network_interface = network.interface;
    created = "2026-08-10T00:00:00Z";
    subnets = [
      network.ipv4
      network.ipv6
    ];
    ipv6_enabled = true;
    internal = false;
    dns_enabled = false;
    ipam_options.driver = "host-local";
    options.isolate = "true";
  };

  clearStaleChromiumProcessLocks = pkgs.writeShellScript "neko-clear-stale-chromium-process-locks" ''
    # The previous container is gone, so persistent locks can only refer to dead runtime state.
    rm -f \
      ${profile}/SingletonCookie \
      ${profile}/SingletonLock \
      ${profile}/SingletonSocket
  '';

  # A tab that activated a prerendered document has a main frame id differing from its
  # target id, which hangs Playwright connectOverCDP (microsoft/playwright#41397).
  chromiumConfig = pkgs.writeText "neko-chromium.conf" ''
    [program:chromium]
    environment=HOME="/home/%(ENV_USER)s",USER="%(ENV_USER)s",DISPLAY="%(ENV_DISPLAY)s"
    command=/usr/bin/chromium
      --no-sandbox
      --window-position=0,0
      --display=%(ENV_DISPLAY)s
      --user-data-dir=/home/neko/chrome-profile
      --remote-debugging-address=127.0.0.1
      --remote-debugging-port=${toString ports.cdp.chromium}
      --no-first-run
      --start-maximized
      --force-dark-mode
      --disable-file-system
      --disable-dev-shm-usage
      --disable-features=Prerender2
    stopsignal=INT
    autorestart=true
    priority=800
    user=%(ENV_USER)s
    stdout_logfile=/var/log/neko/chromium.log
    stdout_logfile_maxbytes=100MB
    stdout_logfile_backups=10
    redirect_stderr=true

    [program:openbox]
    environment=HOME="/home/%(ENV_USER)s",USER="%(ENV_USER)s",DISPLAY="%(ENV_DISPLAY)s"
    command=/usr/bin/openbox --config-file /etc/neko/openbox.xml
    autorestart=true
    priority=300
    user=%(ENV_USER)s
    stdout_logfile=/var/log/neko/openbox.log
    stdout_logfile_maxbytes=100MB
    stdout_logfile_backups=10
    redirect_stderr=true

    # Chromium ignores remote-debugging-address in this image. Keep it on
    # loopback and expose full native CDP through a transport-only relay.
    [program:cdp-relay]
    command=/usr/local/bin/socat TCP-LISTEN:${toString ports.cdp.relay},fork,reuseaddr TCP:127.0.0.1:${toString ports.cdp.chromium}
    autorestart=true
    priority=900
    user=%(ENV_USER)s
    stdout_logfile=/var/log/neko/cdp-relay.log
    stdout_logfile_maxbytes=10MB
    stdout_logfile_backups=2
    redirect_stderr=true
  '';

  chromiumPolicy = pkgs.writeText "neko-chromium-policy.json" (
    builtins.toJSON {
      AutofillAddressEnabled = false;
      AutofillCreditCardEnabled = false;
      AutoplayAllowed = true;
      BrowserAddPersonEnabled = false;
      BrowserGuestModeEnabled = false;
      BrowserLabsEnabled = false;
      BrowserSignin = 0;
      CommandLineFlagSecurityWarningsEnabled = false;
      DefaultCookiesSetting = 1;
      DefaultNotificationsSetting = 2;
      DefaultPopupsSetting = 2;
      DeveloperToolsAvailability = 1;
      EditBookmarksEnabled = false;
      ExtensionInstallBlocklist = [ "*" ];
      ExtensionInstallForcelist = [
        "nngceckbapebfimnlniiiahkandclblb;https://clients2.google.com/service/update2/crx"
      ];
      "3rdparty".extensions.nngceckbapebfimnlniiiahkandclblb.environment.base =
        "https://vaultwarden.mulatta.io";
      FullscreenAllowed = true;
      IncognitoModeAvailability = 1;
      PasswordManagerEnabled = true;
      DownloadDirectory = "/home/neko/staging/downloads";
      PromptForDownloadLocation = false;
      # Agents leave tabs behind; restoring them keeps their pages rendering.
      RestoreOnStartup = 5;
      SyncDisabled = true;
      VideoCaptureAllowed = true;
    }
  );

  secretEnv = config.clan.core.vars.generators.kanidm-neko-oidc.files.env.path;

  closeTabs = pkgs.writeShellApplication {
    name = "neko-close-tabs";
    runtimeInputs = [
      config.virtualisation.podman.package
      pkgs.curl
      pkgs.iproute2
      pkgs.jq
      pkgs.util-linux
      pkgs.websocat
    ];
    text = builtins.readFile ./close-tabs.sh;
  };
  rustfsTransferEnv = config.clan.core.vars.generators.neko-rustfs-transfer.files.env.path;
  rustfsStaging = "staging:neko-transfer";
  mkRustfsTransferService = source: destination: {
    unitConfig.ConditionPathExists = rustfsTransferEnv;
    after = [
      "rustfs.service"
      "systemd-tmpfiles-setup.service"
    ];
    requires = [ "rustfs.service" ];
    environment = {
      RCLONE_CONFIG_STAGING_TYPE = "s3";
      RCLONE_CONFIG_STAGING_PROVIDER = "Other";
      RCLONE_CONFIG_STAGING_ENDPOINT = "http://${config.services.rustfs.settings.RUSTFS_ADDRESS}";
      RCLONE_CONFIG_STAGING_FORCE_PATH_STYLE = "true";
    };
    serviceConfig = {
      Type = "oneshot";
      User = "transfer";
      Group = "transfer";
      UMask = "0007";
      EnvironmentFile = rustfsTransferEnv;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      ReadWritePaths = lib.optional (destination == uploads) destination;
      TimeoutStartSec = "10min";
    };
    script = ''
      exec ${lib.getExe pkgs.rclone} copy \
        --config /dev/null \
        --s3-no-check-bucket \
        --max-depth 1 \
        --max-age ${if destination == uploads then "1d" else "7d"} \
        --ignore-existing \
        --exclude '*.crdownload' \
        --exclude '*.partial' \
        --exclude '.*' \
        ${lib.escapeShellArg source} ${lib.escapeShellArg destination}
    '';
  };
  rustfsTransferTimer = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitInactiveSec = "30s";
      AccuracySec = "1s";
    };
  };
in
{
  clan.core.vars.generators.kanidm-neko-oidc = {
    share = true;
    files.client-secret.secret = true;
    files.env = {
      secret = true;
      restartUnits = [ "podman-neko.service" ];
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      client_secret=$(openssl rand -hex 32 | tr -d '\n')

      printf '%s' "$client_secret" > "$out/client-secret"
      printf 'NEKO_MEMBER_OAUTH_CLIENT_SECRET=%s\n' "$client_secret" > "$out/env"
    '';
  };

  # Retain the old password material for rollback; OAuth never loads it.
  clan.core.vars.generators.neko = {
    files = {
      env = {
        secret = true;
        deploy = false;
      };
      user-password = {
        secret = true;
        deploy = false;
      };
      admin-password = {
        secret = true;
        deploy = false;
      };
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      set -euo pipefail

      openssl rand -hex 24 > "$out/user-password"
      openssl rand -hex 24 > "$out/admin-password"
      {
        printf 'NEKO_MEMBER_MULTIUSER_USER_PASSWORD=%s\n' "$(cat "$out/user-password")"
        printf 'NEKO_MEMBER_MULTIUSER_ADMIN_PASSWORD=%s\n' "$(cat "$out/admin-password")"
      } > "$out/env"
    '';
  };

  # Browser credentials stay local; offsite backup sources exclude this path.
  systemd.tmpfiles.rules = [
    "d ${state} 0700 1000 1000 -"
    "d ${profile} 0700 1000 1000 -"
    "d ${staging} 0750 1000 transfer -"
    # Reading a staged file must not extend its retention.
    "d ${downloads} 2770 1000 transfer mM:1d"
    "d ${uploads} 2770 1000 transfer mM:1d"
    # Inherit transfer access on browser files and browser access on uploads.
    "a+ ${downloads} - - - - d:u::rwx,d:u:1000:rwx,d:g::rwx,d:m::rwx,d:o::---"
    "a+ ${uploads} - - - - d:u::rwx,d:u:1000:rwx,d:g::rwx,d:m::rwx,d:o::---"
  ];

  users.groups.transfer = { };
  users.users.transfer = {
    isSystemUser = true;
    group = "transfer";
    home = "/";
    createHome = false;
  };

  environment.etc."containers/networks/${network.name}.json".source = podmanNetworkConfig;

  mulatta.reach = {
    neko-ui = {
      port = ports.ui.host;
      from = [ "cask" ];
    };
    neko-media = {
      port = ports.media;
      from = "mesh";
    };
    neko-media-udp = {
      port = ports.media;
      proto = "udp";
      from = "mesh";
    };
  };

  # CDP trusts the source host; malt additionally restricts access to job-01.
  mulatta.reach.neko-cdp = {
    port = ports.cdp.host;
    from = [
      "malt"
      "rhesus"
    ];
  };
  systemd.sockets.neko-ui-naru = (naruRelay uiAddresses ports.ui.host).socket;
  systemd.services.neko-ui-naru = (naruRelay uiAddresses ports.ui.host).service;
  # malt's output filter keeps CDP to job-01 for the IPv4 address only.
  systemd.sockets.neko-cdp-naru = (naruRelay [ naru.ipv4 ] ports.cdp.host).socket;
  systemd.services.neko-cdp-naru = (naruRelay [ naru.ipv4 ] ports.cdp.host).service;

  # Keep the browser away from citra and overlay-network services if a visited
  # page compromises Chromium. Internet egress remains available.
  networking.nftables.tables.neko-isolation = {
    family = "inet";
    content = ''
      chain input {
        type filter hook input priority -5; policy accept;
        iifname "${network.interface}" icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert } accept
        iifname "${network.interface}" ct state established,related accept
        iifname "${network.interface}" drop
      }

      chain forward {
        type filter hook forward priority -5; policy accept;
        iifname "${network.interface}" ct state established,related accept
        iifname "${network.interface}" ip daddr {
          10.0.0.0/8,
          100.64.0.0/10,
          127.0.0.0/8,
          169.254.0.0/16,
          172.16.0.0/12,
          192.168.0.0/16
        } drop
        iifname "${network.interface}" ip6 daddr { ::1/128, fc00::/7, fe80::/10 } drop
      }
    '';
  };

  systemd.services.podman-neko = {
    # conmon binds the media port on the Naru address, which networkd assigns only after tinc starts.
    after = [
      "systemd-tmpfiles-setup.service"
      "tincr-naru.service"
    ];
    wants = [ "tincr-naru.service" ];
    serviceConfig.RestartSec = "5s";
    # OCI pre-start removes the old container before persistent process locks are cleared.
    serviceConfig.ExecStartPre = lib.mkAfter [ clearStaleChromiumProcessLocks ];
    restartTriggers = [
      podmanNetworkConfig
      chromiumConfig
      chromiumPolicy
      image
      pkgs.pkgsStatic.socat
    ];
  };

  # Agent-browser leaves pages open over CDP; without CDP it drops the whole
  # browser after two idle minutes, so closing idle pages loses no more.
  clan.core.vars.generators.neko-rustfs-transfer = {
    prompts.secret-key.type = "hidden";
    files.env.secret = true;
    script = ''
      printf 'RCLONE_CONFIG_STAGING_ACCESS_KEY_ID=citra\nRCLONE_CONFIG_STAGING_SECRET_ACCESS_KEY=%s\n' \
        "$(cat "$prompts/secret-key")" > "$out/env"
    '';
  };

  systemd.services.neko-rustfs-export = mkRustfsTransferService downloads "${rustfsStaging}/downloads/";
  systemd.services.neko-rustfs-import = mkRustfsTransferService "${rustfsStaging}/uploads/" uploads;
  systemd.timers.neko-rustfs-export = rustfsTransferTimer;
  systemd.timers.neko-rustfs-import = rustfsTransferTimer;

  systemd.services.neko-close-tabs = {
    requisite = [ "podman-neko.service" ];
    after = [ "podman-neko.service" ];
    environment = {
      CDP_URL = "http://127.0.0.1:${toString ports.cdp.host}";
      UI_PORT = toString ports.ui.container;
      # Below the timer period so slack cannot skip a run: a page closes at
      # the second run that finds it unchanged.
      IDLE_SECONDS = "250";
    };
    # Root reads the container's sockets through nsenter.
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = 60;
      ExecStart = lib.getExe closeTabs;
      StateDirectory = "neko-close-tabs";
    };
  };
  systemd.timers.neko-close-tabs = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "*:0/5";
  };

  virtualisation.oci-containers = {
    backend = "podman";
    containers.neko = {
      inherit image;
      hostname = "neko";
      networks = [ network.name ];
      environmentFiles = [ secretEnv ];
      environment = {
        NEKO_DESKTOP_SCREEN = "1920x1080@30";
        NEKO_MEMBER_PROVIDER = "oauth";
        NEKO_MEMBER_OAUTH_ENABLED = "true";
        NEKO_MEMBER_OAUTH_NAME = "Kanidm";
        NEKO_MEMBER_OAUTH_CLIENT_ID = "neko";
        NEKO_MEMBER_OAUTH_ISSUER_URL = "https://idm.mulatta.io/oauth2/openid/neko";
        NEKO_MEMBER_OAUTH_REDIRECT_URL = "https://neko.mulatta.io/api/oauth/callback";
        NEKO_MEMBER_OAUTH_SCOPES = "openid profile email";
        NEKO_MEMBER_OAUTH_SUBJECT_FIELD = "sub";
        NEKO_MEMBER_OAUTH_USERNAME_FIELD = "preferred_username";
        NEKO_SESSION_COOKIE_ENABLED = "true";
        NEKO_SESSION_COOKIE_SECURE = "true";
        NEKO_WEBRTC_ICELITE = "true";
        NEKO_WEBRTC_NAT1TO1 = naru.ipv6;
        NEKO_WEBRTC_TCPMUX = toString ports.media;
        NEKO_WEBRTC_UDPMUX = toString ports.media;
        TZ = "Asia/Seoul";
      };
      ports = [
        "127.0.0.1:${toString ports.ui.host}:${toString ports.ui.container}/tcp"
        # WebRTC media cannot pass a TCP relay; binding the Naru address keeps it off other interfaces.
        "[${naru.ipv6}]:${toString ports.media}:${toString ports.media}/tcp"
        "[${naru.ipv6}]:${toString ports.media}:${toString ports.media}/udp"
        "127.0.0.1:${toString ports.cdp.host}:${toString ports.cdp.relay}/tcp"
      ];
      volumes = [
        "${profile}:/home/neko/chrome-profile:rw"
        "${downloads}:/home/neko/staging/downloads:rw"
        "${uploads}:/home/neko/staging/uploads:ro"
        "${chromiumConfig}:/etc/neko/supervisord/chromium.conf:ro"
        "${chromiumPolicy}:/etc/chromium/policies/managed/policies.json:ro"
        "${pkgs.pkgsStatic.socat}/bin/socat:/usr/local/bin/socat:ro"
      ];
      extraOptions = [
        "--device=/dev/dri/renderD128:/dev/dri/renderD128"
        "--dns=1.1.1.1"
        "--dns=8.8.8.8"
        "--pids-limit=512"
        "--security-opt=no-new-privileges"
        "--shm-size=2g"
      ];
    };
  };

}
