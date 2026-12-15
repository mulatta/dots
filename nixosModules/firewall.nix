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
            or peer.networking.wg-quick.interfaces.wireguard.address or [ ]
        )
      );
  };
  meshInterfaces = lib.attrNames peerAddresses;
  machines = self.nixosConfigurations // self.darwinConfigurations;
  naruOnly = removeAttrs (lib.filterAttrs (_: host: host.nets ? naru)
    (import self.inputs.dure { inherit lib; }).hosts
  ) (lib.attrNames machines);
  addressesOf =
    iface: peer:
    if machines ? ${peer} then
      peerAddresses.${iface} machines.${peer}.config
    else
      lib.optionals (iface == "tinc.naru") naruOnly.${peer}.nets.naru.addrs;

  admits = lib.concatMap (
    reach:
    map
      (
        { iface, peer }:
        {
          inherit iface peer;
          inherit (reach) proto port;
          addresses = lib.optionals (peer != "mesh") (addressesOf iface peer);
        }
      )
      (
        lib.cartesianProduct {
          iface = reach.via;
          peer = if reach.from == "mesh" then [ "mesh" ] else lib.remove hostName reach.from;
        }
      )
  ) (lib.attrValues config.mulatta.reach);
  meshWide = lib.filter (admit: admit.peer == "mesh") admits;

  opened =
    lib.concatLists (
      lib.mapAttrsToList (
        iface: ports:
        lib.concatMap
          (
            proto:
            let
              key = lib.toUpper proto;
            in
            map (port: {
              inherit iface proto;
              from = port;
              to = port;
            }) ports."allowed${key}Ports"
            ++ map (range: {
              inherit iface proto;
              inherit (range) from to;
            }) ports."allowed${key}PortRanges"
          )
          [
            "tcp"
            "udp"
          ]
      ) firewall.allInterfaces
    )
    ++ map (iface: {
      inherit iface;
      proto = "any";
      from = 0;
      to = 65535;
    }) firewall.trustedInterfaces;

  tinc = 655;
  public = {
    tcp = [ tinc ];
    udp = [
      tinc
      5353
    ]
    ++ lib.optional tailscale.enable tailscale.port;
  };
  onMesh =
    iface:
    lib.any (
      mesh: iface == mesh || lib.hasSuffix "*" iface && lib.hasPrefix (lib.removeSuffix "*" iface) mesh
    ) meshInterfaces;
  declared =
    row:
    row.from == row.to
    && lib.any (
      admit: admit.iface == row.iface && admit.proto == row.proto && admit.port == row.from
    ) meshWide;

  undeclared = lib.filter (row: onMesh row.iface && !declared row) opened;
  exposed = lib.optionals (hostName != config.mulatta.gateway) (
    lib.filter (
      row: row.iface == "default" && !(row.from == row.to && lib.elem row.from public.${row.proto})
    ) opened
  );
  sharedMesh = lib.filter (admit: admit.peer == "mesh" && admit.iface == "wireguard") admits;
  addressless = lib.filter (admit: admit.peer != "mesh" && admit.addresses == [ ]) admits;
  ruleWriters = lib.unique (
    map (def: def.file) options.networking.firewall.extraInputRules.definitionsWithLocations
  );

  show =
    row:
    "${row.iface} ${row.proto} ${toString row.from}"
    + lib.optionalString (row.to != row.from) "-${toString row.to}";
  family = address: if lib.hasInfix ":" address then "ip6" else "ip";
in
{
  options.mulatta = {
    gateway = lib.mkOption {
      type = lib.types.str;
      default = "cask";
      readOnly = true;
      description = "The machine that holds the public address, terminates ingress, and runs the CA.";
    };

    reach = lib.mkOption {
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
                lib.types.nonEmptyListOf (lib.types.enum (lib.attrNames machines ++ lib.attrNames naruOnly))
              );
              example = [ "cask" ];
              description = ''
                Machines that may connect, by their name in this flake or, for a
                Naru member with no configuration here, in dure. `"mesh"`
                admits every peer of the interface, which on Naru includes
                machines of other owners. WireGuard refuses it, since the SBEE
                admin network shares that interface.
              '';
            };
          };
        }
      );
    };

    admits = lib.mkOption {
      readOnly = true;
      type = lib.types.listOf lib.types.attrs;
      description = ''
        `mulatta.reach` resolved to one row per interface and peer: `iface`,
        `proto`, `port`, `peer` (a machine name, or `"mesh"`), and the peer's
        `addresses` on `iface`. The firewall rules are written from these rows, and other
        machines read them to see what this one opens to them.
      '';
    };
  };

  config = {
    mulatta.admits = admits;

    assertions = [
      {
        assertion = firewall.filterForward || firewall.extraForwardRules == "";
        message = "${hostName} sets networking.firewall.extraForwardRules while filterForward is off, so the rules never run. A published container port is forwarded past the input firewall; bind it to loopback and relay it from the host instead.";
      }
      {
        assertion = firewall.enable && config.networking.nftables.enable;
        message = "${hostName} turns off the firewall or nftables, and mulatta.reach writes its rules for the nftables firewall only.";
      }
      {
        assertion = ruleWriters == [ (toString ./firewall.nix) ];
        message = "${hostName} sets networking.firewall.extraInputRules in ${lib.concatStringsSep ", " (lib.remove (toString ./firewall.nix) ruleWriters)}. Declare the port with mulatta.reach, or open it with networking.firewall.interfaces.";
      }
      {
        assertion = undeclared == [ ];
        message = "${hostName} opens ${lib.concatStringsSep ", " (map show undeclared)} on a mesh interface without a declaration. Declare the port with mulatta.reach, with from = \"mesh\" on tinc.naru or a list of machines on wireguard. Port ranges, wildcard interface names, and trustedInterfaces cannot be declared.";
      }
      {
        assertion = exposed == [ ];
        message = "${hostName} opens ${lib.concatStringsSep ", " (map show exposed)} on every interface, and only ${config.mulatta.gateway} is public. Declare a port other machines reach over the mesh with mulatta.reach, or open it on the interface that carries it.";
      }
      {
        assertion = sharedMesh == [ ];
        message = "${hostName} admits every WireGuard peer to ${
          lib.concatMapStringsSep ", " (admit: "${admit.proto} ${toString admit.port}") sharedMesh
        }, and the SBEE admin network shares that interface. List the machines in from.";
      }
      {
        assertion = addressless == [ ];
        message = "${hostName} admits ${
          lib.concatMapStringsSep ", " (admit: "${admit.peer} on ${admit.iface}") addressless
        } through mulatta.reach, but that machine has no address there.";
      }
    ];

    networking.firewall.extraInputRules = lib.concatLines (
      lib.unique (
        lib.concatMap (
          admit:
          map (
            address:
            ''iifname "${admit.iface}" ${family address} saddr ${address} ${admit.proto} dport ${toString admit.port} accept''
          ) admit.addresses
        ) admits
      )
    );
    networking.firewall.interfaces = lib.mkMerge (
      map (admit: {
        ${admit.iface}.${if admit.proto == "tcp" then "allowedTCPPorts" else "allowedUDPPorts"} = [
          admit.port
        ];
      }) meshWide
    );
  };
}
