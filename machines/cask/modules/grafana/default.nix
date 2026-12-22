{
  config,
  lib,
  pkgs,
  ...
}:
let
  domain = "grafana.mulatta.io";
  addr = "127.0.0.1";
  port = 3001;
  idm = config.services.kanidm.server.settings.origin;
  vars = config.clan.core.vars.generators;
  monitoring = "https://taps.n";
  dashboards = pkgs.linkFarm "grafana-dashboards" {
    "hosts.json" = pkgs.writeText "hosts.json" (builtins.toJSON (import ./hosts.nix));
    "puppetroid.json" = pkgs.writeText "puppetroid.json" (builtins.toJSON (import ./puppetroid.nix));
  };
in
{
  services.grafana = {
    enable = true;
    # Grafana 13 no longer bundles the Prometheus data source.
    declarativePlugins = with pkgs.grafanaPlugins; [
      prometheus
      victoriametrics-logs-datasource
    ];

    settings = {
      analytics.reporting_enabled = false;
      server = {
        inherit domain;
        root_url = "https://${domain}/";
        enforce_domain = true;
        http_addr = addr;
        http_port = port;
      };
      security = {
        secret_key = "$__file{${vars.grafana.files.secret-key.path}}";
        cookie_secure = true;
        disable_initial_admin_creation = true;
      };
      users.allow_sign_up = false;
      dashboards.default_home_dashboard_path = "${dashboards}/hosts.json";
      auth.disable_login_form = true;
      "auth.generic_oauth" = {
        enabled = true;
        name = "Kanidm";
        auto_login = true;
        allow_sign_up = true;
        client_id = "grafana";
        client_secret = "$__file{${vars.kanidm-grafana-oidc.files.grafana-secret.path}}";
        scopes = "openid email profile";
        auth_url = "${idm}/ui/oauth2";
        token_url = "${idm}/oauth2/token";
        api_url = "${idm}/oauth2/openid/grafana/userinfo";
        use_pkce = true;
        login_attribute_path = "preferred_username";
        role_attribute_path = "contains(grafana_role[*], 'Admin') && 'Admin' || 'Viewer'";
        role_attribute_strict = true;
      };
    };

    provision = {
      datasources.settings = {
        apiVersion = 1;
        prune = true;
        datasources = [
          {
            name = "VictoriaMetrics";
            uid = "victoriametrics";
            type = "prometheus";
            access = "proxy";
            url = monitoring;
            isDefault = true;
            editable = false;
          }
          {
            name = "VictoriaLogs";
            uid = "victorialogs";
            type = "victoriametrics-logs-datasource";
            access = "proxy";
            url = monitoring;
            editable = false;
          }
        ];
      };
      dashboards.settings = {
        apiVersion = 1;
        providers = [
          {
            name = "dots";
            options.path = dashboards;
            allowUiUpdates = false;
            disableDeletion = true;
          }
        ];
      };
    };
  };

  systemd.services.taps-probe = {
    startAt = "*:0/10";
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      ExecStart = lib.getExe (
        pkgs.writeShellApplication {
          name = "taps-probe";
          runtimeInputs = [
            pkgs.curl
            pkgs.jq
          ];
          text = ''
            query() {
              curl --silent --show-error --fail-with-body --max-time 30 \
                --retry 8 --retry-delay 30 --retry-all-errors \
                --get ${lib.escapeShellArg monitoring}"$1" --data-urlencode "query=$2"
            }

            metrics=$(query /api/v1/query 'time() - max(timestamp(system_uptime))')
            jq -e '.data.result[0].value[1] // empty | tonumber < 600' <<<"$metrics" >/dev/null || {
              echo "newest telegraf sample is older than 10 minutes: $metrics" >&2
              exit 1
            }

            logs=$(query /select/logsql/query '_time:10m | stats count() logs')
            jq -e '.logs | tonumber > 0' <<<"$logs" >/dev/null || {
              echo "no log line in the last 10 minutes: $logs" >&2
              exit 1
            }
          '';
        }
      );
    };
  };

  clan.core.vars.generators.grafana = {
    files.secret-key = {
      secret = true;
      owner = "grafana";
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/secret-key"
    '';
  };

  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    mulatta.securityHeaders = "deny";
    locations."/" = {
      proxyPass = "http://${addr}:${toString port}";
      proxyWebsockets = true;
    };
  };
}
