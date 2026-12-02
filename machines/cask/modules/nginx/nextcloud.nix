{ reach, ... }:
{
  services.nginx.virtualHosts."cloud.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    extraConfig = ''
      client_max_body_size 16G;
      client_body_timeout 3600s;
      proxy_connect_timeout 3600s;
      proxy_send_timeout 3600s;
      proxy_read_timeout 3600s;
    '';

    locations."/" = {
      proxyPass = reach "malt" "nextcloud";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_buffering off;
        proxy_request_buffering off;
      '';
    };

    # Dotfiles and dependency manifests are never served; exact .well-known matches win over this.
    locations."~ ^/(?:\\.(?!well-known/)|composer\\.(?:json|lock)$|package(?:-lock)?\\.json$)".return =
      "404";

    # CalDAV/CardDAV well-known redirects
    locations."= /.well-known/carddav".return = "301 $scheme://$host/remote.php/dav";
    locations."= /.well-known/caldav".return = "301 $scheme://$host/remote.php/dav";
    locations."= /.well-known/webfinger".return = "301 $scheme://$host/index.php/.well-known/webfinger";
    locations."= /.well-known/nodeinfo".return = "301 $scheme://$host/index.php/.well-known/nodeinfo";
  };
}
