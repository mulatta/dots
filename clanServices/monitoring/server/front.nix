{ agents, viewers }:
{
  config,
  lib,
  self,
  ...
}:
let
  allow =
    names:
    lib.concatMapStrings (
      name:
      let
        naru =
          (self.nixosConfigurations.${name} or self.darwinConfigurations.${name}).config.networking.naru;
      in
      "allow ${naru.ipv4};\nallow ${naru.ipv6};\n"
    ) names
    + "deny all;\n";
  to = port: names: extra: {
    proxyPass = "http://127.0.0.1:${toString port}";
    extraConfig = allow names + extra;
  };
  refuse.return = "403";
  name = "${config.networking.hostName}.n";
in
{
  services.nginx = {
    enable = true;
    virtualHosts.${name} = {
      default = true;
      forceSSL = true;
      enableACME = true;
      locations = {
        "/".return = "404";
        # fluent-bit flushes every second from every agent; logging each push would ship the log back.
        "/insert/" = to 9428 agents ''
          access_log off;
          client_max_body_size 32m;
        '';
        "/select/" = to 9428 viewers "";
        "/vmui/" = to 8428 viewers "";
        "/vmalert/" = to 8428 viewers "";
        "/api/v1/" = to 8428 viewers "";
        "/api/v1/admin/" = refuse;
        "/api/v1/import" = refuse;
        "/api/v1/write" = refuse;
        "/alertmanager/" = to 9093 viewers "";
      };
    };
  };

  security.acme.certs.${name}.server = config.dure.ca.acmeURL;

  mulatta.reach = {
    nginx = {
      port = 443;
      from = agents ++ viewers;
    };
    # cask serves ca.n, whose ACME server fetches the HTTP-01 challenge.
    acme-challenge = {
      port = 80;
      from = [ "cask" ];
    };
  };
}
