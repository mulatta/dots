{ reach, ... }:
{
  services.nginx.virtualHosts."cache.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    locations."/" = {
      proxyPass = reach "citra" "harmonia";
      extraConfig = ''
        proxy_buffering off;
      '';
    };
  };
}
