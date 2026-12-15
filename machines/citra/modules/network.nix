{ lib, ... }:
{
  networking = {
    useDHCP = false;
    interfaces.enp10s0.useDHCP = true;

    wireguard.interfaces.wireguard = {
      ips = lib.mkAfter [ "10.100.0.201/32" ];
      peers = lib.mkAfter [
        {
          publicKey = "3fJoR3zVE9zpfKEXqvavLksOlWeFxqZd3f2fFUOkW1Y=";
          endpoint = "141.164.53.203:51820";
          allowedIPs = [ "10.100.0.1/32" ];
          persistentKeepalive = 25;
        }
      ];
    };
  };

  # The initrd has no machine-id, so only a MAC client ID gets it the booted system's lease.
  systemd.network.networks."40-enp10s0".dhcpV4Config.ClientIdentifier = "mac";

  # Enroll after OIDC is available; keep .x DNS and routing intact.
  # tailscale up --login-server=https://hs.mulatta.io --advertise-tags=tag:citra --accept-dns=false
  services.tailscale = {
    enable = true;
    openFirewall = true;
    useRoutingFeatures = "none";
  };
}
