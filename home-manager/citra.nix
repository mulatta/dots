{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  aiPkgs = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  ovis = aiPkgs.ovis.override { runtime = "herdr-core"; };
in
{
  imports = [
    ./modules/ai.nix
    ./modules/calendar
    ./modules/kubernetes.nix
    ./modules/mail
  ];

  services.agentsview-push = {
    enable = true;
    target = "localhost";
  };

  home.packages = [
    pkgs.kanidm_1_12
    pkgs.wl-clipboard
    ovis
  ];

  systemd.user.services.ovis = {
    Unit.Description = "ovis web UI for herdr-core";
    Service = {
      ExecStart = lib.getExe ovis;
      # hc may start the core from here, and its terminals should see the login PATH.
      Environment = "PATH=${
        lib.concatStringsSep ":" [
          "/run/wrappers/bin"
          "${config.home.profileDirectory}/bin"
          "/run/current-system/sw/bin"
        ]
      }";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "default.target" ];
  };

  dconf.enable = true;
  dconf.settings = {
    "org/gnome/desktop/screensaver".lock-enabled = false;
    "org/gnome/desktop/lockdown".disable-lock-screen = true;
  };
}
