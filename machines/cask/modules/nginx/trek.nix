{ reach, ... }:
let
  domain = "trek.mulatta.io";
in
{
  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    mulatta.securityHeaders = "deny";
    extraConfig = ''
      if ($block_dotted) { return 404; }
      # TREK's default BACKUP_UPLOAD_LIMIT_MB, for backup restores.
      client_max_body_size 500M;
    '';

    locations."/" = {
      proxyPass = reach "malt" "trek";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_read_timeout 300s;
        proxy_send_timeout 300s;
      '';
    };

    # MCP streams results over SSE, and TREK sends no X-Accel-Buffering header.
    locations."/mcp" = {
      proxyPass = reach "malt" "trek";
      extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
      '';
    };
  };
}
