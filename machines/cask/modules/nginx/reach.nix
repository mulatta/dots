{ self, ... }:
{
  _module.args.reach =
    host: name:
    "http://${host}.n:${toString self.nixosConfigurations.${host}.config.mulatta.reach.${name}.port}";
}
