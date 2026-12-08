{
  pkgs,
  lib,
  self,
  ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  selfPkgs = self.packages.${system};
  aiPkgs = self.inputs.llm-agents.packages.${system};

in
{
  imports = [
    ./modules/ai.nix
    ./modules/calendar
    ./modules/chat.nix
    ./modules/citra-desktop.nix
    ./modules/darwin-apps
    ./modules/docker.nix
    ./modules/keyboard
    ./modules/kubernetes.nix
    ./modules/mail
    ./modules/obsidian.nix

    ./modules/paneru.nix
    ./modules/zen.nix
    ./modules/zotero.nix
  ];

  services.agentsview-push.enable = true;

  home.packages = [
    selfPkgs.instagram-cli
    selfPkgs.openlogi
    selfPkgs.radicle-desktop
    pkgs.chatgpt
    aiPkgs.hermes-desktop
    aiPkgs.herdr-app
    selfPkgs.rbw-pinentry
    (pkgs.yt-dlp.override { ffmpeg-headless = pkgs.ffmpeg; })
    pkgs.basalt
    pkgs.czkawka-full
    pkgs.tinycast
    pkgs.google-chrome
    pkgs.kanidm_1_12
    pkgs.mpv
    pkgs.tailscale
    pkgs.typora
  ];

  # Public half of the login keychain identity from code-signing-identity.
  targets.darwin.codeSigning.certificateSha1 = "d5f52c1ea9644923482d539ccfc51dc51c920080";

  programs.rbw.settings = {
    pinentry = lib.mkForce selfPkgs.rbw-pinentry;
    lock_timeout = lib.mkForce 3600;
  };
}
