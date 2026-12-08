{ reach, ... }:
let
  domain = "agentsview.mulatta.io";
in
{
  # agentsview has one bearer token and no user login; citra's relay adds the token.
  mulatta.oauth2Proxy.agentsview = {
    description = "OAuth2 Proxy for the agentsview session archive";
    inherit domain;
    upstream = reach "citra" "agentsview";
    port = 4185;
    cookieExpire = "12h";
    extraArgs = [ "--cookie-samesite=lax" ];
  };

  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    mulatta.securityHeaders = "deny";
  };
}
