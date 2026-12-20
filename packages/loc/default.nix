{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:

rustPlatform.buildRustPackage {
  pname = "loc";
  version = "0.4.1-unstable-2026-12-20";

  src = fetchFromGitHub {
    owner = "cgag";
    repo = "loc";
    rev = "ba1a3ebf421c29380a210a328feb639cf5a69cf0";
    hash = "sha256-jjJhZIEcqUB62EuSYmnl2kmR5mA4FqMMoqkHVX7OtHA=";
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
