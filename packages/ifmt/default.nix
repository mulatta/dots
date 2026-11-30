{
  lib,
  python3,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "ifmt";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./ifmt.py
      ./test_ifmt.py
    ];
  };

  nativeCheckInputs = [ python3 ];
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python3 -m unittest -v test_ifmt
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -D -m 0755 ifmt.py $out/bin/ifmt
    substituteInPlace $out/bin/ifmt \
      --replace-fail "#!/usr/bin/env python3" "#!${python3}/bin/python3 -IS"
    runHook postInstall
  '';

  meta = {
    description = "Run a flake's formatter, evaluated through the iets cache";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
    mainProgram = "ifmt";
  };
}
