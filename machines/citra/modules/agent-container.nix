{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    bash
    bc
    cacert
    coreutils
    curl
    diffutils
    fd
    file
    findutils
    git
    gnugrep
    gnused
    gnutar
    gzip
    htmlq
    hurl
    jq
    less
    libarchive
    nix
    openssh
    patch
    procps
    python3
    ripgrep
    tree
    unzip
    util-linux
    w3m
    wget
    which
    xz
    yq-go
    zip
    zstd
  ];

  # nixos-containers bind-mount the host store and daemon socket, so this uses the host daemon.
  nix = {
    enable = true;
    settings.experimental-features = [
      "nix-command"
      "flakes"
    ];
    registry.nixpkgs.to = {
      type = "path";
      path = pkgs.path;
    };
    nixPath = [ "nixpkgs=flake:nixpkgs" ];
  };

  environment.variables.NIX_REMOTE = "daemon";
}
