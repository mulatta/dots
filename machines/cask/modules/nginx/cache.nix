{ reach, ... }:
{
  services.nginx.virtualHosts."cache.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    locations."/" = {
      proxyPass = reach "citra" "harmonia";
      extraConfig = ''
        # Stream NARs instead of spooling them to cask's disk.
        proxy_buffering off;
      '';
    };
  };
}
