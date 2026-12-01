{
  config,
  lib,
  self,
  ...
}:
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

  machines = self.nixosConfigurations // self.darwinConfigurations;
  reaches = lib.attrValues config.mulatta.reach;
  rules =
    reach:
    lib.concatMap (
      peer:
      let
        naru = machines.${peer}.config.networking.naru;
      in
      [
        ''iifname "${reach.via}" ip saddr ${naru.ipv4} ${reach.proto} dport ${toString reach.port} accept''
        ''iifname "${reach.via}" ip6 saddr ${naru.ipv6} ${reach.proto} dport ${toString reach.port} accept''
      ]
    ) (lib.remove hostName reach.from);
  namedRules = lib.unique (lib.concatMap rules (lib.filter (reach: reach.from != "mesh") reaches));
in
{
  options.mulatta.reach = lib.mkOption {
    default = { };
    description = "Ports of this machine that other machines reach over a mesh interface.";
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          port = lib.mkOption {
            type = lib.types.port;
            description = "Port the service listens on.";
          };
          proto = lib.mkOption {
            type = lib.types.enum [
              "tcp"
              "udp"
            ];
            default = "tcp";
            description = "Transport protocol of the port.";
          };
          via = lib.mkOption {
            type = lib.types.enum [ "tinc.naru" ];
            default = "tinc.naru";
            description = "Mesh interface the peers arrive on.";
          };
          from = lib.mkOption {
            type = lib.types.either (lib.types.enum [ "mesh" ]) (
              lib.types.listOf (lib.types.enum (builtins.attrNames machines))
            );
            example = [ "cask" ];
            description = ''
              Machines that may connect, by their name in this flake. `"mesh"`
              admits every peer of the interface, which on Naru includes
              machines of other owners.
            '';
          };
        };
      }
    );
  };

  config = {
    assertions = [
      {
        assertion = hostName == "cask" || open == [ ];
        message = "${hostName} opens ${lib.concatStringsSep ", " open} on every interface, and only cask is public. Open the port on the interface that carries it, with networking.firewall.interfaces or extraInputRules.";
      }
    ];

    networking.firewall.extraInputRules = lib.mkIf (namedRules != [ ]) (lib.concatLines namedRules);
    networking.firewall.interfaces = lib.mkMerge (
      map (reach: {
        ${reach.via}.${if reach.proto == "tcp" then "allowedTCPPorts" else "allowedUDPPorts"} = [
          reach.port
        ];
      }) (lib.filter (reach: reach.from == "mesh") reaches)
    );
  };
}
