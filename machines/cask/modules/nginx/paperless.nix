{ reach, ... }:
let
  uiDomain = "paperless.mulatta.io";
  apiDomain = "paperless-api.mulatta.io";
in
{
  # Paperless uses native OIDC against Kanidm. Keep nginx as a plain reverse
  # proxy so SSO state stays in Paperless/django-allauth instead of trusting
  # reverse-proxy auth headers.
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

  # Token-auth API surface for automation. Keep this narrower than the UI
  # vhost: Paperless REST endpoints live under /api/, including document
  # download/preview endpoints used by clients after token authentication.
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
