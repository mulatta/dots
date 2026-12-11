{
  lib,
  radicle-httpd,
  zstd,
}:
# tar.zst archive downloads shell out to zstd, which nixpkgs leaves off PATH.
radicle-httpd.overrideAttrs (old: {
  nativeCheckInputs = (old.nativeCheckInputs or [ ]) ++ [ zstd ];
  # nixpkgs' tests run its own unpatched package, so they do not test this one.
  passthru = old.passthru // {
    tests = { };
  };
  postFixup = (old.postFixup or "") + ''
    for program in $out/bin/*; do
      wrapProgram "$program" --prefix PATH : ${lib.makeBinPath [ zstd ]}
    done
  '';
})
