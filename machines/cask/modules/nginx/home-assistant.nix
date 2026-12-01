{ reach, ... }:
let
  domain = "home.mulatta.io";
in
{
  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    mulatta.securityHeaders = "deny";
    extraConfig = ''
      if ($block_dotted) { return 404; }
    '';

    locations = {
      "~ ^/\\.well-known/".extraConfig = "return 404;";
      "/" = {
        proxyPass = reach "malt" "home-assistant";
        proxyWebsockets = true;
        extraConfig = ''
          proxy_buffering off;
          proxy_read_timeout 3600s;
          proxy_send_timeout 3600s;
        '';
      };
    };
  };
}
