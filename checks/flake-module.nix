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

          nixosTests = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            agentsview = pkgs.testers.runNixOSTest (
              import ../nixosModules/agentsview/test.nix { inherit self; }
            );
            asterisk = pkgs.testers.runNixOSTest ../machines/citra/modules/asterisk/test.nix;
            rustic = pkgs.testers.runNixOSTest ../nixosModules/rustic/test.nix;
            stalwart = pkgs.testers.runNixOSTest (
              import ../machines/cask/modules/stalwart/test.nix { inherit self; }
            );
          };

        in
        nixosMachines
        // darwinMachines
        // packages
        // packageTests
        // devShells
        // homeConfigurations
        // nixosTests;
    };
}
