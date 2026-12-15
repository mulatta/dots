{
  config,
  inputs,
  ...
}:
{
  imports = [ inputs.zhost.homeModules.zotero ];

  targets.darwin.managedApps = [ "${config.home.homeDirectory}/Applications/Zotero.app" ];

  programs.zotero = {
    enable = true;
    apiUrl = "https://zotero.mulatta.io/";
    wwwUrl = "https://zotero.mulatta.io/";
    streamUrl = "wss://zotero.mulatta.io/stream/";
    prefs."extensions.zotero.automaticTags" = false;
  };
}
