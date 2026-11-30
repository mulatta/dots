{ config, lib, ... }:
let
  inherit (config.networking) firewall hostName;
  tailscale = config.services.tailscale;
  tinc = 655;
  mdns = 5353;
  open =
    map (port: "tcp ${toString port}") (lib.subtractLists [ tinc ] firewall.allowedTCPPorts)
    ++ map (port: "udp ${toString port}") (
      lib.subtractLists (
        [
          tinc
          mdns
        ]
        ++ lib.optional tailscale.enable tailscale.port
      ) firewall.allowedUDPPorts
    )
    ++ map (range: "tcp ${toString range.from}-${toString range.to}") firewall.allowedTCPPortRanges
    ++ map (range: "udp ${toString range.from}-${toString range.to}") firewall.allowedUDPPortRanges;
in
{
  assertions = [
    {
      assertion = hostName == "cask" || open == [ ];
      message = "${hostName} opens ${lib.concatStringsSep ", " open} on every interface, and only cask is public. Open the port on the interface that carries it, with networking.firewall.interfaces or extraInputRules.";
    }
  ];
}
