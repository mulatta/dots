{ reach, ... }:
let
  uiDomain = "paperless.mulatta.io";
  apiDomain = "paperless-api.mulatta.io";
in
{
  services.nginx.virtualHosts.${uiDomain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    mulatta.securityHeaders = "deny";
    extraConfig = ''
      if ($block_dotted) { return 404; }
      client_max_body_size 256M;
    '';

    locations."/" = {
      proxyPass = reach "malt" "paperless";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
      '';
    };
  };

  services.nginx.virtualHosts.${apiDomain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    mulatta.securityHeaders = "deny";
    extraConfig = ''
      if ($block_dotted) { return 404; }
      client_max_body_size 256M;
    '';

    locations."~ ^/api/" = {
      proxyPass = reach "malt" "paperless";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
      '';
    };

    locations."/".return = "404";
  };
}
