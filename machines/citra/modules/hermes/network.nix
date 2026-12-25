{
  config,
  lib,
  self,
  ...
}:
let
  inherit (config.containers.hermes) hostAddress;
  iface = "ve-hermes";
  onLoopback = port: {
    host = "127.0.0.1";
    inherit port;
  };
  proxied = {
    hindsight-api = onLoopback (
      lib.toInt config.systemd.services.hindsight-api.environment.HINDSIGHT_API_PORT
    );
    searxng = onLoopback config.services.searx.settings.server.port;
    neko-cdp = onLoopback config.mulatta.reach.neko-cdp.port;
    youtube-mcp = onLoopback config.services.flakelets.services.youtube-mcp.settings.port;
    paperless-mcp = {
      host = "malt.n";
      inherit (self.nixosConfigurations.malt.config.mulatta.reach.paperless-mcp) port;
    };
  };
in
{
  networking.nat = {
    enable = true;
    internalInterfaces = [ iface ];
    externalInterface = "enp10s0";
  };
  # systemd's own network file for ve-* adds addresses and a masquerade, which hide hostAddress from the container.
  systemd.network.networks."10-${iface}" = {
    matchConfig.Name = iface;
    linkConfig.Unmanaged = true;
  };
  networking.firewall.interfaces.${iface} = {
    allowedTCPPorts = [
      53
    ]
    ++ lib.mapAttrsToList (_: service: service.port) proxied;
    allowedUDPPorts = [ 53 ];
  };
  services.resolved.settings.Resolve.DNSStubListenerExtra = hostAddress;
  # The NixOS firewall does not filter forwarded traffic.
  networking.nftables.tables.hermes-isolation = {
    family = "inet";
    content = ''
      chain forward {
        type filter hook forward priority -5; policy accept;
        iifname "${iface}" ct state established,related accept
        iifname "${iface}" ip daddr { 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16 } drop
        iifname "${iface}" ip6 daddr { ::1/128, fc00::/7, fe80::/10 } drop
      }
    '';
  };
  systemd.sockets = lib.mapAttrs' (
    name: service:
    lib.nameValuePair "hermes-proxy-${name}" {
      wantedBy = [ "sockets.target" ];
      listenStreams = [ "${hostAddress}:${toString service.port}" ];
      socketConfig.FreeBind = true;
    }
  ) proxied;
  systemd.services = lib.mapAttrs' (
    name: service:
    lib.nameValuePair "hermes-proxy-${name}" {
      serviceConfig = {
        ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${service.host}:${toString service.port}";
        DynamicUser = true;
        PrivateTmp = true;
      };
    }
  ) proxied;

  # FODs run in the host namespace and would bypass the container's isolation.
  nix.firewall = {
    enable = true;
    allowPrivateNetworks = false;
    extraNftablesRules = [
      # nixpkgs' resolved.nix opens only UDP to the stub.
      "ip daddr { 127.0.0.53, 127.0.0.54 } tcp dport 53 accept"
      # Missing from nixpkgs' private ranges.
      "ip daddr 100.64.0.0/10 counter drop"
      "ip6 daddr fc00::/7 counter drop"
    ];
  };
  networking.nftables.flushRuleset = false;
}
