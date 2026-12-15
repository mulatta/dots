{
  python3,
  openssh,
  gitMinimal,
  nixVersions,
  gh,
  tea,
  coreutils,
  lib,
  makeWrapper,
  ifmt,
  iets,
}:
let
  runtimeDeps = [
    gitMinimal
    nixVersions.latest
    coreutils
    gh
    tea
    ifmt
    iets
  ];
in
python3.pkgs.buildPythonApplication {
  pname = "merge-when-green";
  version = "0.3.0";
  src = ./.;
  format = "other";

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ gitMinimal ];
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python -m unittest -v test_merge_when_green
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -D -m 0755 merge-when-green.py $out/bin/merge-when-green

    # System openssh may have features ours lacks: https://github.com/nix-community/nixos-anywhere/issues/62
    wrapProgram $out/bin/merge-when-green \
      --prefix PATH : ${lib.makeBinPath runtimeDeps} --suffix PATH : ${lib.makeBinPath [ openssh ]}
    runHook postInstall
  '';

  meta = with lib; {
    description = "Merge a PR when the CI is green (supports GitHub and Gitea)";
    license = licenses.mit;
    platforms = platforms.all;
    mainProgram = "merge-when-green";
  };
}
