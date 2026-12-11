{
  lib,
  radicle-httpd,
  zstd,
}:
# tar.zst archive downloads shell out to zstd, which nixpkgs leaves off PATH.
radicle-httpd.overrideAttrs (old: {
  nativeCheckInputs = (old.nativeCheckInputs or [ ]) ++ [ zstd ];
  postFixup = (old.postFixup or "") + ''
    for program in $out/bin/*; do
      wrapProgram "$program" --prefix PATH : ${lib.makeBinPath [ zstd ]}
    done
  '';
})
