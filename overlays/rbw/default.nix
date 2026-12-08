final: prev: {
  # macOS has no runtime dir, so rbw puts its agent socket under $TMPDIR, which
  # nix develop and direnv replace per shell; see README.md.
  rbw =
    if prev.stdenv.hostPlatform.isDarwin then
      prev.symlinkJoin {
        inherit (prev.rbw) pname version meta;
        paths = [ prev.rbw ];
        nativeBuildInputs = [ final.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/rbw \
            --run 'export TMPDIR="$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)"'
        '';
      }
    else
      prev.rbw;
}
