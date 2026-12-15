{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs_22,
  makeWrapper,
}:

buildNpmPackage (finalAttrs: {
  pname = "instagram-cli";
  version = "2.2.0";

  src = fetchFromGitHub {
    owner = "supreme-gg-gg";
    repo = "instagram-cli";
    tag = "ts-v${finalAttrs.version}";
    hash = "sha256-1k2HxqnwaBdIjDC4vfK9Nb4FsvLYL/Ii+BdHDwatvWc=";
  };

  npmDepsHash = "sha256-uLoLQysBIxIFeUbxahDk6ZI1qNiJ0JGlG/nqjge77r0=";

  nodejs = nodejs_22;

  makeCacheWritable = true;

  nativeBuildInputs = [ makeWrapper ];

  # sharp and esbuild install scripts fetch binaries that @img/sharp-* and @esbuild/* already ship.
  npmInstallFlags = [ "--ignore-scripts" ];

  # buildNpmPackage prunes before the build, which needs devDependencies.
  dontNpmPrune = true;

  buildPhase = ''
    runHook preBuild

    node node_modules/.bin/patch-package

    npm run build

    npm prune --omit=dev --ignore-scripts

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/{bin,lib/instagram-cli}
    cp -r dist $out/lib/instagram-cli/
    cp -r node_modules $out/lib/instagram-cli/

    makeWrapper ${lib.getExe nodejs_22} $out/bin/instagram-cli \
      --add-flags "$out/lib/instagram-cli/dist/cli.js"

    runHook postInstall
  '';

  meta = with lib; {
    description = "The unofficial CLI and terminal client for Instagram";
    homepage = "https://github.com/supreme-gg-gg/instagram-cli";
    license = licenses.mit;
    maintainers = [ maintainers.mulatta ];
    mainProgram = "instagram-cli";
  };
})
