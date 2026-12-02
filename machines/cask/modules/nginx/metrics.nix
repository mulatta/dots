let
  domain = "metrics.mulatta.io";
in
{
  # The VictoriaMetrics, VictoriaLogs, and Alertmanager UIs on taps have no
  # login of their own, so this proxy is their identity gate.
  mulatta.oauth2Proxy.metrics = {
    description = "OAuth2 Proxy for the monitoring UIs on taps";
    inherit domain;
    upstream = "https://taps.n";
    port = 4184;
    cookieExpire = "12h";
    # taps.n answers only for its own name.
    extraArgs = [ "--pass-host-header=false" ];
  };

  services.nginx.virtualHosts.${domain} = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    mulatta.securityHeaders = "deny";
    locations."= /".return = "302 /vmui/";
  };
}
