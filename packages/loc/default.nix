{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:

rustPlatform.buildRustPackage {
  pname = "loc";
  version = "0.5.0-unstable-2026-12-26";

  src = fetchFromGitHub {
    owner = "cgag";
    repo = "loc";
    rev = "3d88f4877763e2796e6a10dacedda48d8070d681";
    hash = "sha256-dQ3fOVPStLnd7z0QwjuF6/1VoMAF6HEAL/0384DljO0=";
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
