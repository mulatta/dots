{ config, lib, ... }:
let
  cert = "${config.networking.hostName}.ts.mulatta.io";
  slots = lib.range 0 9;
  upstreams = lib.listToAttrs (
    map (n: lib.nameValuePair (toString (8440 + n)) "127.0.0.1:${toString (8900 + n)}") slots
    ++ map (n: lib.nameValuePair (toString (8450 + n)) "psi.ts.mulatta.io:${toString (8900 + n)}") slots
  );
  ports = map lib.toInt (lib.attrNames upstreams);
in
{
  security.acme.certs.${cert}.group = config.services.nginx.group;

  services.nginx.enable = true;
  services.nginx.appendHttpConfig = ''
    map $server_port $dev_upstream {
    ${lib.concatStrings (lib.mapAttrsToList (port: upstream: "  ${port} ${upstream};\n") upstreams)}}
  '';
  services.nginx.virtualHosts."dev.${cert}" = {
    serverName = cert;
    onlySSL = true;
    useACMEHost = cert;
    listen = lib.concatMap (port: [
      {
        addr = "0.0.0.0";
        inherit port;
        ssl = true;
      }
      {
        addr = "[::]";
        inherit port;
        ssl = true;
      }
    ]) ports;
    locations."/" = {
      proxyPass = "http://$dev_upstream";
      proxyWebsockets = true;
      recommendedProxySettings = true;
      extraConfig = ''
        resolver 100.100.100.100 valid=30s;
        proxy_buffering off;
        proxy_read_timeout 3600s;
      '';
    };
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = ports;
}
