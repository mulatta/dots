{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:

rustPlatform.buildRustPackage {
  pname = "loc";
  version = "0.4.1-unstable-2026-12-23";

  src = fetchFromGitHub {
    owner = "cgag";
    repo = "loc";
    rev = "67fe7a9cb92c645af6ef6383f75c62a8572349ee";
    hash = "sha256-qMb3Nw6PPDlFP6TxPYMvOC8JiHY4FZ54aotsMHmjKpU=";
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
