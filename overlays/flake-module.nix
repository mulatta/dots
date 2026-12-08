{
  inputs,
  ...
}:
{
  flake.overlays.default = inputs.nixpkgs.lib.composeManyExtensions [
    (import ./dbus-broker)
    (import ./miniflux)
    (import ./gitea)
    (import ./radicle-httpd)
    (import ./rbw)
    (import ./hindsight { inherit inputs; })
  ];

  perSystem =
    { system, ... }:
    {
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        overlays = [
          inputs.self.overlays.default
        ];
      };
    };
}
