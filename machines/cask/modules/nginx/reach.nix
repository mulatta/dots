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

  # Upstreams aimed at a port the other machine keeps closed.
  closed = lib.filter (
    { host, port, ... }:
    lib.any (backend: lib.elem host backend.hosts && !lib.elem "${host}:${port}" backend.open) backends
  ) config.mulatta.upstreams;
in
{
  _module.args.reach =
    host: name:
    "http://${host}.n:${toString self.nixosConfigurations.${host}.config.mulatta.reach.${name}.port}";

  assertions = map (
    {
      vhost,
      location,
      host,
      port,
      ...
    }:
    {
      assertion = false;
      message = "${vhost} ${location} proxies to ${host}:${port}, which that machine does not open to ${hostName}. Declare the port there with mulatta.reach.";
    }
  ) closed;
}
