{ reach, ... }:
let
  domain = "msgvault.mulatta.io";
in
{
  # msgvault has one owner key and no user login; citra's relay adds the key.
  mulatta.oauth2Proxy.msgvault = {
    description = "OAuth2 Proxy for the msgvault message archive";
    inherit domain;
    upstream = reach "citra" "msgvault";
    port = 4186;
    cookieExpire = "12h";
    extraArgs = [ "--cookie-samesite=lax" ];
  };

  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    mulatta.securityHeaders = "deny";
  };
}
