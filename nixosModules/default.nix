{
  self,
  lib,
  ...
}:
{
  imports = [
    self.inputs.srvos.nixosModules.common
    self.inputs.srvos.nixosModules.mixins-terminfo
    self.inputs.srvos.nixosModules.mixins-nix-experimental
    self.inputs.srvos.nixosModules.mixins-trusted-nix-caches
    self.inputs.fast-nix-gc.nixosModules.default
    ./acme.nix
    ./agentsview
    ./dns-client.nix
    ./firewall.nix
    ./i18n.nix
    ./minimal-docs.nix
    ./msgvault
    ./nginx.nix
    ./miniflux
    ./nftables.nix
    ./sctp.nix
    ./journald.nix
    ./nix-daemon.nix
    ./thermald.nix
    ./update-prefetch.nix
    ./users.nix
    ./zfs.nix

    ./naru.nix
    self.inputs.dure.nixosModules.naru
    self.inputs.dure.nixosModules.ca
  ];

  srvos.flake = { inherit (self) inputs; };
  srvos.registerSelf = false;
  clan.core.settings.state-version.enable = true;

  # Timezone - Asia/Seoul for all machines (override srvos UTC default)
  time.timeZone = lib.mkForce "Asia/Seoul";

  # Disable unnecessary documentation to reduce build time
  documentation.info.enable = false;
  documentation.doc.enable = false;

  # Use memory more efficiently
  zramSwap.enable = lib.mkDefault true;

  security.sudo.execWheelOnly = lib.mkForce false;
  programs.nano.enable = false;
}
