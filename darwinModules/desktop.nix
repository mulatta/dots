{ ... }:
{
  system.defaults.dock = {
    autohide = true;
    autohide-delay = 0.1;
    autohide-time-modifier = 0.6;
    show-recents = false;
    wvous-br-corner = 14;
    wvous-tr-corner = 12;
    wvous-tl-corner = 11;

    persistent-apps = [
      "/System/Applications/Calendar.app"
      "/System/Applications/Reminders.app"
      "/System/Applications/Messages.app"
      "/System/Applications/Mail.app"
      "/System/Applications/System Settings.app"
      "/Applications/Claude.app"
      # Listing apps home-manager installs, such as zen-browser, duplicates their Dock icons.
      "/Applications/KakaoTalk.app"
    ];
  };

  system.defaults.controlcenter = {
    BatteryShowPercentage = true;
    Bluetooth = true;
  };

  system.defaults.loginwindow.GuestEnabled = false;

  system.defaults.CustomUserPreferences."com.apple.HIToolbox" = {
    AppleFnUsageType = 1;
  };

  system.defaults.finder = {
    FXPreferredViewStyle = "clmv";
    ShowPathbar = true;
    ShowStatusBar = true;
    _FXSortFoldersFirst = true;
    _FXSortFoldersFirstOnDesktop = true;
    NewWindowTarget = "Home";
  };
  system.defaults.CustomUserPreferences."com.apple.finder" = {
    ShowExternalHardDrivesOnDesktop = false;
    ShowRemovableMediaOnDesktop = false;
    WarnOnEmptyTrash = false;
  };
}
