{ hostPkgs, lib, ... }:
let
  machineOf = {
    taps = "taps";
    viewer = "cask";
    agent = "malt";
  };
  host = "${machineOf.taps}.n";

  reads = [
    "/api/v1/query?query=1"
    "/api/v1/query_range?query=1&step=60"
    "/api/v1/labels"
    "/prometheus/api/v1/query?query=1"
    "/vmui/"
    "/prometheus/vmui/"
    "/select/logsql/query?query=*"
    "/select/logsql/field_names?query=*"
    "/select/vmui/"
    "/vmalert/"
    "/vmalert/api/v1/rules"
    "/alertmanager/"
  ];
  refused =
    lib.concatMap
      (path: [
        path
        "/prometheus${path}"
      ])
      [
        "/api/v1/admin/tsdb/snapshot"
        "/api/v1/import"
        "/api/v1/write"
      ];
  row = from: status: path: { inherit from path status; };
  spec =
    map (row "viewer" 200) reads
    ++ map (row "agent" 403) reads
    ++ map (row "viewer" 403) refused
    ++ [
      (row "viewer" 404 "/")
      (row "agent" 405 "/insert/jsonline")
    ];

  selfSignedCert = hostPkgs.runCommand "${host}-cert" { nativeBuildInputs = [ hostPkgs.openssl ]; } ''
    mkdir $out
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 36500 \
      -subj /CN=${host} -addext subjectAltName=DNS:${host} \
      -keyout $out/key.pem -out $out/cert.pem
  '';
in
{
  name = "taps-front";

  defaults =
    {
      config,
      pkgs,
      self,
      ...
    }:
    let
      naru = name: self.nixosConfigurations.${machineOf.${name}}.config.networking.naru;
      own = naru config.networking.hostName;
    in
    {
      virtualisation.interfaces."tinc.naru".vlan = 1;
      networking.interfaces."tinc.naru" = {
        ipv4.addresses = [
          {
            address = own.ipv4;
            prefixLength = 12;
          }
        ];
        ipv6.addresses = [
          {
            address = own.ipv6;
            prefixLength = 16;
          }
        ];
      };
      networking.hosts = {
        ${(naru "taps").ipv4} = [ host ];
        ${(naru "taps").ipv6} = [ host ];
      };
      environment.systemPackages = [ pkgs.curl ];
    };

  nodes.viewer = { };
  nodes.agent = { };
  nodes.taps =
    { pkgs, self, ... }:
    let
      stub = pkgs.writers.writePython3 "stub-backend" { } ''
        import sys
        from http.server import BaseHTTPRequestHandler, HTTPServer


        class Answer(BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.end_headers()


        HTTPServer(("127.0.0.1", int(sys.argv[1])), Answer).serve_forever()
      '';
    in
    {
      imports = [
        (import ./front.nix {
          viewers = [ machineOf.viewer ];
          agents = [ machineOf.agent ];
        })
        (import ./metrics.nix { agents = [ ]; })
        ./logs.nix
        ../../../nixosModules/firewall.nix
        ../../../nixosModules/nftables.nix
        ../../../nixosModules/nginx.nix
        self.inputs.dure.nixosModules.ca
      ];

      services.nginx.virtualHosts.${host} = {
        enableACME = lib.mkForce false;
        sslCertificate = "${selfSignedCert}/cert.pem";
        sslCertificateKey = "${selfSignedCert}/key.pem";
      };
      security.acme.certs = lib.mkForce { };

      systemd.services =
        lib.mapAttrs
          (_: port: {
            wantedBy = [ "multi-user.target" ];
            serviceConfig.ExecStart = "${stub} ${toString port}";
          })
          {
            stub-vmalert = 8880;
            stub-alertmanager = 9093;
          };
    };

  testScript = ''
    import json

    start_all()
    for port in [443, 8428, 9428, 8880, 9093]:
        taps.wait_for_open_port(port)

    clients = {"viewer": viewer, "agent": agent}
    for client in clients.values():
        client.wait_for_unit("multi-user.target")

    curl = "curl --silent --output /dev/null --write-out '%{http_code}' --max-time 10 --cacert ${selfSignedCert}/cert.pem"
    wrong = []
    for row in json.load(open("${builtins.toFile "taps-front-spec.json" (builtins.toJSON spec)}")):
        for family in ["--ipv4", "--ipv6"]:
            _, got = clients[row["from"]].execute(f"{curl} {family} 'https://${host}{row['path']}'")
            if int(got) != row["status"]:
                wrong.append(f"{row['from']} {family} {row['path']}: got {got}, want {row['status']}")
    assert not wrong, "\n".join(wrong)
  '';
}
