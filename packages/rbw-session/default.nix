{
  lib,
  python3Packages,
  rbw,
  symlinkJoin,
  makeWrapper,
}:

let
  app = python3Packages.buildPythonApplication {
    pname = "rbw-session";
    version = "0.1.0";

    src = ./.;

    pyproject = true;

    build-system = [ python3Packages.hatchling ];

    pythonImportsCheck = [
      "rbw_session.cli"
      "rbw_session.wrapper"
    ];

    checkPhase = ''
      runHook preCheck
      python -m unittest discover -s tests
      runHook postCheck
    '';
  };
in
symlinkJoin {
  pname = "rbw-session";
  inherit (app) version;

  paths = [ rbw ];

  nativeBuildInputs = [ makeWrapper ];

  postBuild = ''
    rm $out/bin/rbw
    makeWrapper ${lib.getExe' app "rbw-wrapper"} $out/bin/rbw \
      --set RBW_SESSION_REAL_RBW ${lib.getExe rbw}
    makeWrapper ${lib.getExe' app "rbw-session"} $out/bin/rbw-session \
      --set RBW_SESSION_REAL_RBW ${lib.getExe rbw}
  '';

  meta = {
    description = "rbw that unlocks with a stored rbw-ng session key";
    mainProgram = "rbw";
    license = lib.licenses.mit;
    platforms = lib.platforms.darwin ++ lib.platforms.linux;
  };
}
