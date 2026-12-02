{
  config,
  lib,
  options,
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

  peerAddresses = {
    "tinc.naru" = peer: [
      peer.networking.naru.ipv4
      peer.networking.naru.ipv6
    ];
    # The SBEE admin network shares the interface, and its IPv4 addresses are not ours to trust.
    wireguard =
      peer:
      map (address: lib.head (lib.splitString "/" address)) (
        lib.filter (lib.hasInfix ":") (
          peer.networking.wireguard.interfaces.wireguard.ips
            or peer.networking.wg-quick.interfaces.wireguard.address
        )
      );
  };
  meshInterfaces = lib.attrNames peerAddresses;
  machines = self.nixosConfigurations // self.darwinConfigurations;
  reaches = lib.concatMap (reach: map (via: reach // { inherit via; }) reach.via) (
    lib.attrValues config.mulatta.reach
  );
  rules =
    reach:
    lib.concatMap (
      peer:
      map (
        address:
        let
          family = if lib.hasInfix ":" address then "ip6" else "ip";
        in
        ''iifname "${reach.via}" ${family} saddr ${address} ${reach.proto} dport ${toString reach.port} accept''
      ) (peerAddresses.${reach.via} machines.${peer}.config)
    ) (lib.remove hostName reach.from);
  namedRules = lib.unique (lib.concatMap rules (lib.filter (reach: reach.from != "mesh") reaches));
  ruleWriters = lib.unique (
    map (def: def.file) options.networking.firewall.extraInputRules.definitionsWithLocations
  );
  undeclared =
    via:
    let
      opened = firewall.interfaces.${via} or { };
      declared =
        proto:
        map (reach: reach.port) (
          lib.filter (reach: reach.via == via && reach.from == "mesh" && reach.proto == proto) reaches
        );
    in
    map (port: "tcp ${toString port}") (
      lib.subtractLists (declared "tcp") (lib.unique (opened.allowedTCPPorts or [ ]))
    )
    ++ map (port: "udp ${toString port}") (
      lib.subtractLists (declared "udp") (lib.unique (opened.allowedUDPPorts or [ ]))
    );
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
            type = lib.types.nonEmptyListOf (lib.types.enum meshInterfaces);
            default = [ "tinc.naru" ];
            description = "Mesh interfaces the peers arrive on.";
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
        message = "${hostName} opens ${lib.concatStringsSep ", " open} on every interface, and only cask is public. Declare a port other machines reach over the mesh with mulatta.reach, or open it on the interface that carries it.";
      }
      {
        assertion = ruleWriters == [ (toString ./firewall.nix) ];
        message = "${hostName} sets networking.firewall.extraInputRules in ${lib.concatStringsSep ", " (lib.remove (toString ./firewall.nix) ruleWriters)}. Declare the port with mulatta.reach, or open it with networking.firewall.interfaces.";
      }
    ]
    ++ map (via: {
      assertion = undeclared via == [ ];
      message = "${hostName} opens ${lib.concatStringsSep ", " (undeclared via)} on ${via} without a declaration. Declare the port with mulatta.reach, from = \"mesh\" for every peer of ${via}.";
    }) meshInterfaces;

    networking.firewall.extraInputRules = lib.concatLines namedRules;
    networking.firewall.interfaces = lib.mkMerge (
      map (reach: {
        ${reach.via}.${if reach.proto == "tcp" then "allowedTCPPorts" else "allowedUDPPorts"} = [
          reach.port
        ];
      }) (lib.filter (reach: reach.from == "mesh") reaches)
    );
  };
}
