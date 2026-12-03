{
  inputs,
  pkgs,
  ...
}:
let
  designSystem = inputs.design-system.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  programs.obsidian = {
    enable = true;
    cli.enable = true;
    # themes and communityPlugins would also generate appearance.json and community-plugins.json, which the Vault repository owns.
    vaults.Vault.settings.extraFiles = {
      "themes/Wongoji".source = designSystem.obsidian-theme;
      "plugins/sequence-blocks".source = designSystem.obsidian-sequence-plugin;
    };
  };
}
