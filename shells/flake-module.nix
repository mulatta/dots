{
  perSystem =
    {
      inputs',
      pkgs,
      ...
    }:
    let
      clan = inputs'.clan-core.packages.clan-cli;
    in
    {
      devShells.default = pkgs.mkShellNoCC {
        nativeBuildInputs = [
          inputs'.clan-core.packages.default
          inputs'.flops.packages.default
          (clan.pythonRuntime.withPackages (ps: [
            ps.invoke
            ps.pyyaml
            (ps.toPythonModule clan)
          ]))
          pkgs.openssl
          pkgs.sops
          pkgs.ssh-to-age
          pkgs.age
        ];
      };
    };
}
