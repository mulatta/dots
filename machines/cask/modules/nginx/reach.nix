{
  config,
  lib,
  self,
  ...
}:
let
  inherit (config.networking) hostName;

  # What each other machine opens to this host.
  backends = lib.mapAttrsToList (
    name: machine:
    let
      inherit (machine.config.networking) naru;
      hosts = [
        "${name}.n"
        naru.ipv4
        "[${naru.ipv6}]"
      ];
      admitted = lib.filter (
        admit:
        admit.iface == "tinc.naru"
        && admit.proto == "tcp"
        && lib.elem admit.peer [
          "mesh"
          hostName
        ]
      ) machine.config.mulatta.admits;
    in
    {
      inherit hosts;
      open = lib.concatMap (admit: map (host: "${host}:${toString admit.port}") hosts) admitted;
    }
  ) (removeAttrs self.nixosConfigurations [ hostName ]);

  # Where each proxyPass and each oauth2-proxy upstream points.
  targets =
    lib.concatLists (
      lib.mapAttrsToList (
        vhost:
        { locations, ... }:
        lib.mapAttrsToList (location: { proxyPass, ... }: { inherit vhost location proxyPass; }) locations
      ) config.services.nginx.virtualHosts
    )
    ++ lib.concatMap (
      {
        domain,
        paths,
        upstream,
        ...
      }:
      map (location: {
        vhost = domain;
        inherit location;
        proxyPass = upstream;
      }) paths
    ) (lib.attrValues config.mulatta.oauth2Proxy);

  upstreams = lib.concatMap (
    {
      vhost,
      location,
      proxyPass,
    }:
    let
      found = builtins.match "([a-z]+)://([^/:]+|\\[[^]]+])(:[0-9]+)?.*" (toString proxyPass);
      scheme = lib.elemAt found 0;
      port = lib.elemAt found 2;
    in
    lib.optional (found != null) {
      inherit vhost location;
      authority =
        lib.elemAt found 1
        + (
          if port != null then
            port
          else if scheme == "https" then
            ":443"
          else
            ":80"
        );
    }
  ) targets;

  # Upstreams aimed at a port the other machine keeps closed.
  closed = lib.filter (
    { authority, ... }:
    lib.any (
      backend:
      lib.any (host: authority == host || lib.hasPrefix "${host}:" authority) backend.hosts
      && !lib.elem authority backend.open
    ) backends
  ) upstreams;
in
{
  _module.args.reach =
    host: name:
    "http://${host}.n:${toString self.nixosConfigurations.${host}.config.mulatta.reach.${name}.port}";

  assertions = map (
    {
      vhost,
      location,
      authority,
    }:
    {
      assertion = false;
      message = "${vhost} ${location} proxies to ${authority}, which that machine does not open to ${hostName}. Declare the port there with mulatta.reach.";
    }
  ) closed;
}
