{
  config,
  self,
  ...
}:
let
  cask = self.nixosConfigurations.cask.config.networking.naru;
  hermes = config.containers.hermes;
  port = 9120;
in
{
  containers.hermes.config = {
    services.hermes.dashboard = {
      host = "0.0.0.0";
      publicUrl = "https://hermes.mulatta.io";
      oidc = {
        issuer = "https://idm.mulatta.io/oauth2/openid/hermes";
        clientId = "hermes";
      };
    };
    networking.firewall.allowedTCPPorts = [ hermes.config.services.hermes.dashboard.port ];
  };

  services.nginx.enable = true;
  services.nginx.virtualHosts."hermes.mulatta.io" = {
    listen = [
      {
        addr = config.networking.naru.ipv4;
        inherit port;
      }
      {
        addr = "[${config.networking.naru.ipv6}]";
        inherit port;
      }
    ];
    extraConfig = ''
      allow ${cask.ipv4};
      allow ${cask.ipv6};
      deny all;
    '';
    locations."/" = {
      proxyPass = "http://${hermes.localAddress}:${toString hermes.config.services.hermes.dashboard.port}";
      proxyWebsockets = true;
      recommendedProxySettings = false;
      # Hermes issues Secure session cookies only when the forwarded scheme stays https.
      extraConfig = ''
        proxy_set_header Host hermes.mulatta.io;
        proxy_set_header X-Forwarded-Host hermes.mulatta.io;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-For $http_x_forwarded_for;
        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
      '';
    };
  };

  mulatta.reach.hermes-dashboard = {
    inherit port;
    from = [ config.mulatta.gateway ];
  };
}
