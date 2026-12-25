{
  config,
  lib,
  pkgs,
  ...
}:
{
  homebrew.enable = true;
  system.activationScripts.homebrew.text = lib.mkIf config.homebrew.enable (
    lib.mkBefore ''
      if [[ ! -f "${config.homebrew.prefix}/bin/brew" ]]; then
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
      fi
    ''
  );

  # Homebrew 5.0 removed --no-quarantine without a replacement.
  homebrew.onActivation.cleanup = "uninstall";
  homebrew.onActivation.upgrade = true;

  homebrew.casks = [
    # keep-sorted start
    "aldente"
    "alt-tab"
    "bettershot"
    "bitwarden"
    "claude"
    "devonthink"
    "gureumkim"
    "hancom-word"
    "linphone"
    "microsoft-excel"
    "microsoft-powerpoint"
    "microsoft-word"
    "nextcloud"
    "onedrive"
    "secretive"
    "zoom"
    # No zotero cask: a second Zotero would share programs.zotero's profile and corrupt sync.
    # keep-sorted end
  ];

  # App Store apps live in ../app-store, since brew bundle's mas path fails before mas exists.

  environment.etc."ssh/ssh_config.d/secretive.conf".text = ''
    Host *
      IdentityAgent ~/Library/Containers/com.maxgoedjen.Secretive.SecretAgent/Data/socket.ssh
  '';

  fonts.packages = [ pkgs.nerd-fonts.fira-code ];
}
