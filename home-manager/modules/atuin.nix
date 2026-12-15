{
  programs.atuin = {
    enable = true;
    daemon.enable = true;

    enableBashIntegration = false;
    enableFishIntegration = false;
    enableNushellIntegration = false;
    enableZshIntegration = false;

    settings = {
      auto_sync = true;
      sync_address = "https://atuin.mulatta.io";
      daemon = {
        autostart = false;
        sync_frequency = 3600;
      };
    };
  };
}
