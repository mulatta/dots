{
  config,
  lib,
  self,
  ...
}:
let
  inherit (config.containers.hermes) hostAddress;
  iface = "ve-hermes";
  pint = self.nixosConfigurations.pint.config;
  loopbackServices = {
    hindsight-api = lib.toInt config.systemd.services.hindsight-api.environment.HINDSIGHT_API_PORT;
    searxng = config.services.searx.settings.server.port;
    neko-cdp = config.mulatta.reach.neko-cdp.port;
    youtube-mcp = config.services.flakelets.services.youtube-mcp.settings.port;
  };
  relays =
    lib.mapAttrs (_: port: {
      host = "127.0.0.1";
      inherit port;
    }) loopbackServices
    // lib.genAttrs [ "puppetroid-kakaotalk" "puppetroid-sms" "puppetroid-screen" ] (name: {
      host = pint.networking.naru.ipv4;
      inherit (pint.mulatta.reach.${name}) port;
    })
    // {
      agentgateway = {
        host = "psi.n";
        port = 8100;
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
  boot.kernel.sysctl."net.ipv6.conf.${iface}.accept_ra" = 0;
  networking.firewall.interfaces.${iface} = {
    allowedTCPPorts = [
      53
    ]
    ++ lib.mapAttrsToList (_: relay: relay.port) relays;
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
    name: relay:
    lib.nameValuePair "hermes-proxy-${name}" {
      wantedBy = [ "sockets.target" ];
      listenStreams = [ "${hostAddress}:${toString relay.port}" ];
      socketConfig = {
        FreeBind = true;
        # conntrack forgets a half-closed connection after 60 s, and the firewall then drops its FIN.
        KeepAlive = true;
        KeepAliveTimeSec = 30;
        KeepAliveIntervalSec = 10;
      };
    }
  ) relays;
  systemd.services = lib.mapAttrs' (
    name: relay:
    lib.nameValuePair "hermes-proxy-${name}" {
      serviceConfig = {
        ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${relay.host}:${toString relay.port}";
        DynamicUser = true;
        PrivateTmp = true;
      };
    }
  ) relays;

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
