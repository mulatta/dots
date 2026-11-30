{
  lib,
  iets,
  makeWrapper,
  symlinkJoin,
}:
symlinkJoin {
  pname = "iets";
  inherit (iets) version meta;
  paths = [ iets ];
  nativeBuildInputs = [ makeWrapper ];
  # The n client sets plugin-files in the system nix.conf for nix, and iets warns about it on every run.
  postBuild = ''
    wrapProgram $out/bin/iets --run ${lib.escapeShellArg ''
      export NIX_CONFIG="''${NIX_CONFIG:+$NIX_CONFIG
      }plugin-files ="''}
  '';
}
