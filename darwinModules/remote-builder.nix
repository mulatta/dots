{
  config,
  lib,
  self,
  ...
}:
let
  grpcSupported = !lib.hasInfix "pre" config.nix.package.version;
  certs = config.sops.secrets;
  # nix-grpc-store finds the root-only client pair in /run/nix-grpc-store, not in the URI.
  grpcUri = "grpc://psi.sjanglab.org:50051?ca-cert=${certs.nix-grpc-ca-cert.path}";
in
{
  # Client module only extends options shared by NixOS and nix-darwin.
  imports = [ self.inputs.nix-grpc-store.nixosModules.client ];

  programs.nix-grpc-store.enable = grpcSupported;

  sops.secrets = {
    nix-grpc-ca-cert = {
      path = "/run/nix-grpc-store/ca.crt";
      mode = "0444";
    };
    nix-grpc-client-cert = {
      path = "/run/nix-grpc-store/client.crt";
      mode = "0444";
    };
    nix-grpc-client-key = {
      path = "/run/nix-grpc-store/client.key";
      mode = "0400";
    };
  };

  nix.distributedBuilds = true;

  nix.buildMachines = lib.optionals grpcSupported [
    {
      hostName = grpcUri;
      protocol = null;
      systems = [ "x86_64-linux" ];
      maxJobs = 24;
      supportedFeatures = [
        "big-parallel"
        "kvm"
        "nixos-test"
      ];
    }
  ];
}
