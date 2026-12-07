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

  # agentsview names a project from a `<repo>.worktrees` folder; herdr only sets the parent.
  herdrApp = aiPkgs.herdr-app.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace defaults/mods/worktree/main.js \
        --replace-fail '/''${this.repo.name}/''${slug(branch)}' '/''${this.repo.name}.worktrees/''${slug(branch)}' \
        --replace-fail '/''${r.name}/.' '/''${r.name}.worktrees/.'
    '';
  });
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

  home.packages = [
    selfPkgs.instagram-cli
    selfPkgs.openlogi
    selfPkgs.radicle-desktop
    pkgs.chatgpt
    aiPkgs.hermes-desktop
    herdrApp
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
