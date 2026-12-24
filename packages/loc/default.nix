{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:

rustPlatform.buildRustPackage {
  pname = "loc";
  version = "0.4.1-unstable-2026-12-24";

  src = fetchFromGitHub {
    owner = "cgag";
    repo = "loc";
    rev = "3f8b6e1d2001d8c520752235623275de9ce01aac";
    hash = "sha256-kDw3px5cAugASxoL1uSle0EwcaNI2SwbHJwPp0ch3KY=";
  };

  cargoHash = "sha256-3MtXTo3qvBfIFBWVVMUMqYBwCBq4jp78Qe2ZGk2KnGM=";

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    $out/bin/loc --version | grep -F "loc 0.5.0" > /dev/null

    runHook postInstallCheck
  '';

  meta = {
    description = "Fast line counter for source code";
    homepage = "https://github.com/cgag/loc";
    license = lib.licenses.mit;
    mainProgram = "loc";
  };
}
