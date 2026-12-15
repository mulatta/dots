{ self, ... }:
{
  perSystem =
    {
      config,
      lib,
      pkgs,
      system,
      ...
    }:
    {
      checks =
        let
          nixosMachines =
            lib.mapAttrs' (name: cfg: lib.nameValuePair "nixos-${name}" cfg.config.system.build.toplevel)
              (
                lib.filterAttrs (_: cfg: cfg.pkgs.stdenv.hostPlatform.system == system) (
                  self.nixosConfigurations or { }
                )
              );

          darwinMachines = lib.mapAttrs' (name: cfg: lib.nameValuePair "darwin-${name}" cfg.system) (
            lib.filterAttrs (_: cfg: cfg.pkgs.stdenv.hostPlatform.system == system) (
              self.darwinConfigurations or { }
            )
          );

          homeConfigurations = lib.mapAttrs' (
            name: cfg: lib.nameValuePair "home-manager-${name}" cfg.activationPackage
          ) (config.legacyPackages.homeConfigurations or { });

          packages = lib.mapAttrs' (name: lib.nameValuePair "package-${name}") config.packages;
          packageTests = lib.concatMapAttrs (
            name: pkg: lib.mapAttrs' (test: lib.nameValuePair "package-${name}-test-${test}") (pkg.tests or { })
          ) config.packages;
          devShells = lib.mapAttrs' (name: lib.nameValuePair "devShell-${name}") config.devShells;

          nixosModules = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux (
            lib.mapAttrs' (name: lib.nameValuePair "nixosModule-${name}") {
              agentsview = pkgs.callPackage ../nixosModules/agentsview/tests/full.nix { inherit self; };
              agentsview-minimal = pkgs.callPackage ../nixosModules/agentsview/tests/minimal.nix {
                inherit self;
              };
              rustic-zfs = pkgs.callPackage ../nixosModules/rustic/tests/zfs.nix { };
            }
          );

        in
        nixosMachines
        // darwinMachines
        // packages
        // packageTests
        // devShells
        // homeConfigurations
        // nixosModules;
    };
}
