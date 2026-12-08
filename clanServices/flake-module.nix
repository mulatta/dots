{ self, ... }:
{
  clan.modules.acme-knot = ./acme-knot;
  clan.modules.monitoring = ./monitoring;
  clan.modules.rustic = ./rustic;

  perSystem =
    {
      lib,
      pkgs,
      system,
      ...
    }:
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        vm-taps-front = pkgs.testers.runNixOSTest {
          imports = [ ./monitoring/server/front_test.nix ];
          node.specialArgs = { inherit self; };
        };
      };
    };
}
