{
  self,
  config,
  pkgs,
  ...
}:
let
  cask = self.nixosConfigurations.cask.config.networking.naru;
  domain = "rss.mulatta.io";
  port = 8080;
  rsshub = "http://127.0.0.1:${toString config.services.rsshub.settings.PORT}";
in
{
  clan.core.vars.generators.kanidm-miniflux-oidc = {
    share = true;
    files.client-secret.secret = true;
    files.env = {
      secret = true;
      restartUnits = [ "miniflux.service" ];
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      client_secret=$(openssl rand -hex 32 | tr -d '\n')

      printf '%s' "$client_secret" > "$out/client-secret"
      printf 'OAUTH2_CLIENT_SECRET=%s\n' "$client_secret" > "$out/env"
    '';
  };

  clan.core.vars.generators.miniflux-seungwon = {
    files.api-token.secret = true;
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/api-token"
    '';
  };

  services.miniflux = {
    enable = true;
    package = self.packages.${pkgs.stdenv.hostPlatform.system}.miniflux;
    createDatabaseLocally = true;
    adminCredentialsFile = config.clan.core.vars.generators.kanidm-miniflux-oidc.files.env.path;
    config = {
      LISTEN_ADDR = "[::]:${toString port}";
      BASE_URL = "https://${domain}";
      HTTPS = 1;
      CREATE_ADMIN = 0;
      OAUTH2_PROVIDER = "oidc";
      OAUTH2_CLIENT_ID = "miniflux";
      OAUTH2_REDIRECT_URL = "https://${domain}/oauth2/oidc/callback";
      OAUTH2_OIDC_DISCOVERY_ENDPOINT = "https://idm.mulatta.io/oauth2/openid/miniflux";
      OAUTH2_USER_CREATION = 1;
      DISABLE_LOCAL_AUTH = 1;
      # RSSHub is loopback-only, which Miniflux's SSRF guard blocks by default.
      FETCHER_ALLOW_PRIVATE_NETWORKS = 1;
      # Cold-cache GitHub README feeds through RSSHub exceed Miniflux's 20 s default.
      HTTP_CLIENT_TIMEOUT = 120;
      POLLING_FREQUENCY = 30;
      # Miniflux never repolls a feed parked after 3 errors; 0 lets it recover.
      POLLING_PARSING_ERROR_LIMIT = 0;
      CLEANUP_ARCHIVE_READ_DAYS = 60;
      CLEANUP_ARCHIVE_UNREAD_DAYS = 180;
    };

    provision = {
      enable = true;
      package = self.packages.${pkgs.stdenv.hostPlatform.system}.miniflux-sync;
      apiEndpoint = "http://[::1]:${toString port}";

      users.seungwon = {
        username = "seungwon";
        apiTokenFile = config.clan.core.vars.generators.miniflux-seungwon.files.api-token.path;
        openidConnectId = "a0ccbfe4-dfa2-44d5-ab46-cfe2701c1704";
        stylesheet = ./custom.css;
        javascript = ./custom.js;
        feeds = {
          geeknews = {
            url = "http://feeds.feedburner.com/geeknews-feed";
            category = "Dev";
            crawler = true;
            scraperRules = ".topictitle a.bold.ud, #topic_contents";
            rewriteRules = ''remove(".view-con, .view-file")'';
          };

          githubTrendingRust = {
            title = "GitHub Trend - Rust";
            url = "${rsshub}/github/trending-readme/daily/rust?limit=20";
            category = "GitHub Trending";
          };

          githubTrendingPython = {
            title = "GitHub Trend - Python";
            url = "${rsshub}/github/trending-readme/daily/python?limit=20";
            category = "GitHub Trending";
          };

          githubTrendingGo = {
            title = "GitHub Trend - Go";
            url = "${rsshub}/github/trending-readme/daily/go?limit=20";
            category = "GitHub Trending";
          };

          githubTrendingTypescript = {
            title = "GitHub Trend - Typescript";
            url = "${rsshub}/github/trending-readme/daily/typescript?limit=20";
            category = "GitHub Trending";
          };
        };
      };
    };
  };

  # FETCHER_ALLOW_PRIVATE_NETWORKS opens every private network; only loopback and cask stay.
  systemd.services.miniflux.serviceConfig = {
    IPAddressAllow = [
      "127.0.0.1/32"
      "::1/128"
      # The private-network deny also drops replies to cask's proxy.
      "${cask.ipv4}/32"
      "${cask.ipv6}/128"
    ];
    IPAddressDeny = [
      "10.0.0.0/8"
      "172.16.0.0/12"
      "192.168.0.0/16"
      "169.254.0.0/16"
      "fc00::/7"
      "fe80::/10"
    ];
  };

  mulatta.reach.miniflux = {
    inherit port;
    from = [ config.mulatta.gateway ];
  };
}
