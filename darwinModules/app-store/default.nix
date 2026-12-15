{
  config,
  lib,
  pkgs,
  ...
}:
let
  apps = {
    Goodnotes = 1444383602;
    KakaoTalk = 869223134;
    Tailscale = 1475387142;
    WireGuard = 1451685025;
    Xcode = 497799835;
  };
in
{
  environment.systemPackages = [ pkgs.mas ];

  # nix-darwin only runs its predefined activation scripts, so hook into postActivation.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    echo "Syncing apps from the App Store..." >&2
    PATH="${lib.makeBinPath [ pkgs.mas ]}:$PATH" ${pkgs.python3.interpreter} ${./declarative-app-store.py} ${config.system.primaryUser} ${toString (lib.attrValues apps)}
  '';

  system.defaults.CustomSystemPreferences."/Library/Preferences/com.apple.commerce".AutoUpdate = true;
}
