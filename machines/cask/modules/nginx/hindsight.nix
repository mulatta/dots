{ reach, ... }:
let
  domain = "hindsight.mulatta.io";
in
{
  # The Hindsight control plane supports only a shared access key, so this proxy gates identity.
  mulatta.oauth2Proxy.hindsight = {
    description = "OAuth2 Proxy for the Hindsight control plane";
    inherit domain;
    upstream = reach "citra" "hindsight";
    port = 4183;
    cookieExpire = "12h";
  };

  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    mulatta.securityHeaders = "deny";
    locations."/".extraConfig = ''
      client_max_body_size 100M;
    '';
  };
}
