{ reach, ... }:
let
  domain = "rss.mulatta.io";
in
{
  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    # Miniflux sends its own security headers, so this vhost adds only the scanner filter.
    extraConfig = ''
      if ($block_dotted) { return 404; }
    '';

    locations."/" = {
      proxyPass = reach "malt" "miniflux";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_hide_header Strict-Transport-Security;
        proxy_read_timeout 300s;
        proxy_send_timeout 300s;
      '';
    };
  };
}
