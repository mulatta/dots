{
  config,
  lib,
  self,
  ...
}:
let
  cask = self.nixosConfigurations.cask.config.networking.naru;
  hermes = config.containers.hermes;
  port = 9120;
  dashboardPort = hermes.config.systemd.services.hermes-dashboard.environment.DASHBOARD_PORT;
in
{
  containers.hermes.config.networking.firewall.allowedTCPPorts = [ (lib.toInt dashboardPort) ];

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
      proxyPass = "http://${hermes.localAddress}:${dashboardPort}";
      proxyWebsockets = true;
      recommendedProxySettings = false;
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
