{
  pkgs,
  lib,
  config,
  inputs,
  self,
  ...
}:
let
  selfPkgs = self.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  imports = [
    ./modules/agentsview-push.nix
    ./modules/atuin.nix
    ./modules/bat.nix
    ./modules/fonts.nix
    ./modules/helix
    ./modules/stow.nix
    ./modules/yazi
  ];

  xdg.enable = true;

  dconf.enable = lib.mkDefault false;

  home.enableNixpkgsReleaseCheck = false;

  manual.html.enable = false;
  manual.manpages.enable = false;
  manual.json.enable = false;

  home.username = lib.mkDefault "seungwon";
  home.stateVersion = "25.05";
  home.homeDirectory =
    if pkgs.stdenv.hostPlatform.isDarwin then
      "/Users/${config.home.username}"
    else
      "/home/${config.home.username}";

  programs.home-manager.enable = true;

  nixpkgs.config = import ./config.nix { };

  nix.package = pkgs.nixVersions.latest;

  # tmux plugins (e.g. tmux-thumbs) ship their .tmux files under
  # share/tmux-plugins/, which is not part of the default output set.
  home.extraOutputsToInstall = [ "share/tmux-plugins" ];

  home.packages = [
    config.nix.package
  ]
  ++ (with pkgs; [
    # Nix tools
    nh
    nix-diff
    nix-output-monitor
    nix-prefetch
    nix-tree
    nixd
    nixpkgs-review
    nurl
    nvd

    # Shell & terminal
    # bat is configured in ./modules/bat.nix (programs.bat).
    btop
    direnv
    eza
    sesh
    skim
    starship
    tmux
    tmuxPlugins.tmux-thumbs
    zoxide
    zsh
    (if stdenv.hostPlatform.isDarwin then ghostty-bin else ghostty)

    # Git
    gh
    gh-dash
    tea
    git
    git-lfs
    git-absorb
    jujutsu
    mergiraf
    worktrunk

    # CLI utilities
    ast-grep
    delta
    diffutils
    dust
    fd
    findutils
    gawk
    gnugrep
    gnumake
    gnused
    gnutar
    grex
    gum
    hexyl
    hyperfine
    jq
    ouch
    procs
    ripgrep
    sd
    sendme
    shellcheck
    stow
    uutils-coreutils-noprefix
    ty
    uv
    xcp
    xz
    yq-go

    # Security
    age
    age-plugin-yubikey
    sops
    yubikey-manager

    # Radicle
    # Radicle node transport leaks private repos until the next major release.
    # radicle-node

    # Analysis
    csvlens
    duckdb

    # Debugging
    dnsutils
    graphicsmagick
  ])
  ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux (
    with pkgs;
    [
      binutils
      gdb
      lsof
      strace
    ]
  )
  ++ [
    # Custom packages
    selfPkgs.loc
    selfPkgs.ifmt
    selfPkgs.iets
    selfPkgs.maiao
    selfPkgs.merge-when-green
    selfPkgs.miniflux-sync
  ]
  ++ (
    let
      system = pkgs.stdenv.hostPlatform.system;
    in
    [
      # External flakes
      inputs.niks3.packages.${system}.niks3
      inputs.zsh-helix-mode.packages.${system}.zsh-helix-mode
      inputs.direnv-instant.packages.${system}.default
    ]
  );

  xdg.configFile."direnv/lib/iets.sh".source = "${inputs.iets}/nix/direnvrc";

  home.sessionVariables = {
    LC_COLLATE = "C.UTF-8";
    NIKS3_SERVER_URL = "https://niks3.mulatta.io";
    GH_PATH = "gh";
  };

  # rbw asks through pinentry only while rbw-session holds no session key
  # (packages/rbw-session/README.md).
  programs.rbw = {
    enable = true;
    package = selfPkgs.rbw-session;
    settings = {
      email = "seungwon@mulatta.io";
      base_url = "https://vaultwarden.mulatta.io";
      lock_timeout = 3600;
      sync_interval = 3600;
      pinentry = if pkgs.stdenv.hostPlatform.isDarwin then pkgs.pinentry_mac else pkgs.pinentry-curses;
    };
  };
}
