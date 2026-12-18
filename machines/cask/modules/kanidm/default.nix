{
  pkgs,
  config,
  ...
}:
let
  domain = "idm.mulatta.io";
  baseDomain = "mulatta.io";
  bindAddress = "127.0.0.1";
  port = 8443;
  stalwartTokenFile = "/var/lib/stalwart-mail/kanidm-token";

  oauth2 = import ./oauth2.nix {
    inherit pkgs config baseDomain;
  };
in
{
  imports = [
    ./mail-sender.nix
    ./noa.nix
    ./onboarding.nix
    ./people.nix
    ./posix-passwords.nix
  ];

  services.kanidm = {
    server.enable = true;
    client.enable = true;
    package = pkgs.kanidmWithSecretProvisioning_1_12;

    client.settings = {
      uri = "https://${domain}";
    };

    server.settings = {
      inherit domain;
      origin = "https://${domain}";
      bindaddress = "${bindAddress}:${toString port}";

      ldapbindaddress = "127.0.0.1:3636";

      # kanidm requires TLS on its own listener.
      tls_chain = "/var/lib/acme/${domain}/fullchain.pem";
      tls_key = "/var/lib/acme/${domain}/key.pem";

      http_client_address_info = {
        x-forward-for = [ "127.0.0.1" ];
      };

      online_backup = {
        path = "/var/backup/kanidm/";
        schedule = "0 3 * * *";
        versions = 7;
      };
    };

    provision = {
      enable = true;
      autoRemove = true;

      groups = {
        headscale_users.members = [ "seungwon" ];
        mail_users = {
          members = [
            "seungwon"
            "gitea_notify"
            "kanidm_notify"
            "noa"
            "vaultwarden_notify"
          ];
        };
        cloud_users = {
          members = [
            "seungwon"
          ];
        };
        task_users = {
          members = [ "seungwon" ];
        };
        paperless_users = {
          members = [
            "seungwon"
            "noa"
          ];
        };
        trek_users = {
          members = [
            "seungwon"
            "friends"
          ];
        };
        fitness_users = {
          members = [ "seungwon" ];
        };
        rss_users = {
          members = [ "seungwon" ];
        };
        bookmark_users = {
          members = [ "seungwon" ];
        };
        git_users = {
          members = [ "seungwon" ];
        };
        zotero_users = {
          members = [ "seungwon" ];
        };
        neko_users = {
          members = [ "seungwon" ];
        };
        neko_admins = {
          members = [ "seungwon" ];
        };
        rustfs_users.members = [ "seungwon" ];
        rustfs_admins.members = [ "seungwon" ];
        media_users = {
          members = [ "seungwon" ];
        };
        homeassistant_users = {
          members = [ "seungwon" ];
        };
        agentsview_users = {
          members = [ "seungwon" ];
        };
        hermes_users = {
          members = [ "seungwon" ];
        };
        hindsight_users = {
          members = [ "seungwon" ];
        };
        vaultwarden_users.members = [ "seungwon" ];
        monitoring_users = {
          members = [ "seungwon" ];
        };
        chat_users = {
          members = [ "seungwon" ];
        };
        admins = {
          members = [ "seungwon" ];
        };
      };

      persons = {
        # Outside git_users, so its SMTP credentials cannot log in to Gitea.
        gitea_notify = {
          displayName = "Gitea notifications";
          mailAddresses = [ "git@${baseDomain}" ];
        };
        kanidm_notify = {
          displayName = "Kanidm notifications";
          mailAddresses = [ "idm@${baseDomain}" ];
        };
        vaultwarden_notify = {
          displayName = "Vaultwarden notifications";
          mailAddresses = [ "vaultwarden@${baseDomain}" ];
          enableUnix = true;
        };
      };

      systems.oauth2 = oauth2.clients;
    };
  };

  services.telegraf.extraConfig.inputs.x509_cert = [
    {
      sources = [ "tcp://127.0.0.1:${toString port}" ];
      tags.acme_cert = domain;
    }
  ];

  security.acme.certs.${domain} = {
    group = "nginx";
    webroot = "/var/lib/acme/acme-challenge";
    reloadServices = [
      "kanidm.service"
      "nginx.service"
    ];
  };

  systemd.tmpfiles.rules = [
    "d /var/backup/kanidm 0750 kanidm kanidm -"
  ];

  users.users.kanidm.extraGroups = [ "nginx" ];

  systemd.services.kanidm = {
    after = [
      "acme-${domain}.service"
      "acme-finished-${domain}.target"
    ];
    wants = [ "acme-finished-${domain}.target" ];
  };

  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    locations."/" = {
      proxyPass = "https://${bindAddress}:${toString port}";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_ssl_verify off;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
      '';
    };
  };

  systemd.services.kanidm-stalwart-token = {
    description = "Generate Kanidm service account token for Stalwart";
    after = [ "kanidm.service" ];
    requires = [ "kanidm.service" ];
    path = [ config.services.kanidm.package ];
    unitConfig.ConditionPathExists = "!${stalwartTokenFile}";
    script = ''
      set -euo pipefail
      if ! kanidm self whoami -D idm_admin 2>/dev/null | grep -q idm_admin; then
        echo "Error: idm_admin not logged in. Run 'kanidm login -D idm_admin' first."
        exit 1
      fi

      kanidm service-account create -D idm_admin stalwart_ldap "Stalwart Mail LDAP" idm_admins || true

      kanidm group add-members -D idm_admin idm_people_pii_read stalwart_ldap || echo "WARN: Failed to add stalwart_ldap to idm_people_pii_read"

      TOKEN=$(kanidm service-account api-token generate -D idm_admin stalwart_ldap "ldap-bind" 2>&1 | tail -1)

      install -m 600 -o stalwart-mail -g stalwart-mail /dev/null "${stalwartTokenFile}"
      echo -n "$TOKEN" > "${stalwartTokenFile}"
      echo "Stalwart LDAP token generated successfully."
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "root";
    };
  };

  clan.core.vars.generators = oauth2.generators;
}
