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
    self.inputs.harmonia.nixosModules.harmonia
    ./acme.nix
    ./agentsview
    ./dns-client.nix
    ./firewall.nix
    ./i18n.nix
    ./minimal-docs.nix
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

  time.timeZone = lib.mkForce "Asia/Seoul";

  documentation.info.enable = false;
  documentation.doc.enable = false;

  zramSwap.enable = lib.mkDefault true;

  security.sudo.execWheelOnly = lib.mkForce false;
  programs.nano.enable = false;
}
