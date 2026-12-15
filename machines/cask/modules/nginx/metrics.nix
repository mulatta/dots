let
  domain = "metrics.mulatta.io";
in
{
  # The VictoriaMetrics, VictoriaLogs and Alertmanager UIs have no login of their own.
  mulatta.oauth2Proxy.metrics = {
    description = "OAuth2 Proxy for the monitoring UIs on taps";
    inherit domain;
    upstream = "https://taps.n";
    port = 4184;
    cookieExpire = "12h";
    extraArgs = [ "--pass-host-header=false" ];
  };

  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    mulatta.securityHeaders = "deny";
    locations."= /".return = "302 /vmui/";
  };
}
