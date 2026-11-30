{ servers }:
{ self, ... }:
{
  imports = [ self.inputs.srvos.nixosModules.mixins-telegraf ];

  mulatta.reach.telegraf = {
    port = 9273;
    from = servers;
  };
}
