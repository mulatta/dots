{
  lib,
  stdenvNoCC,
  buildGo127Module,
  fetchFromGitHub,
  bun,
  installAgentSkills,
  sqlite,
  versionCheckHook,
  writableTmpDirAsHomeHook,
}:

buildGo127Module (finalAttrs: {
  pname = "msgvault";
  version = "0.27.0";

  src = fetchFromGitHub {
    owner = "kenn-io";
    repo = "msgvault";
    tag = "v${finalAttrs.version}";
    hash = "sha256-VpbtkTXZlwcoaNN/Y7SpSCAtO4f/LKJLrwM6pnEpBt0=";
  };

  vendorHash = "sha256-z4YhlZ3c9kn5GfOU/Fg3klTG/RtG8iA0rbKEA6KCPDM=";

  subPackages = [ "cmd/msgvault" ];

  nativeBuildInputs = [
    installAgentSkills
    writableTmpDirAsHomeHook
  ];
  buildInputs = [ sqlite ];

  tags = [
    "fts5"
    "sqlite_vec"
    "kit_posthog_disabled"
  ];

  ldflags = [
    "-s"
    "-w"
    "-X go.kenn.io/msgvault/cmd/msgvault/cmd.Version=v${finalAttrs.version}"
    "-X go.kenn.io/msgvault/cmd/msgvault/cmd.Distribution=nix"
  ];

  # Not preBuild: goModules inherits it.
  preConfigure = ''
    cp -R ${finalAttrs.passthru.web}/. internal/web/dist/
  '';

  dontInstallAgentSkills = true;
  postInstall = ''
    $out/bin/msgvault skills install --dir "$TMPDIR/skills"
    for skill in "$TMPDIR"/skills/*/; do
      installSkill "''${skill%/}"
    done
  '';

  doCheck = false;

  nativeInstallCheckInputs = [ versionCheckHook ];
  versionCheckProgramArg = "version";
  versionCheckKeepEnvironment = [ "HOME" ];
  doInstallCheck = true;

  passthru.node_modules = stdenvNoCC.mkDerivation {
    pname = "msgvault-web-node_modules";
    inherit (finalAttrs) version src;

    sourceRoot = "${finalAttrs.src.name}/web";

    impureEnvVars = lib.fetchers.proxyImpureEnvVars ++ [
      "GIT_PROXY_COMMAND"
      "SOCKS_SERVER"
    ];

    nativeBuildInputs = [
      bun
      writableTmpDirAsHomeHook
    ];

    dontConfigure = true;

    # All platforms, so the hash is the same on every builder.
    buildPhase = ''
      runHook preBuild
      bun install --cpu="*" --os="*" --frozen-lockfile --ignore-scripts --no-progress
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      cp -R node_modules $out
      runHook postInstall
    '';

    dontFixup = true;

    outputHash = "sha256-Fks7M2WT7kBpY3pbi2dU19ZYWUkwesDynpUP7w87FNM=";
    outputHashAlgo = "sha256";
    outputHashMode = "recursive";
  };

  passthru.web = stdenvNoCC.mkDerivation {
    pname = "msgvault-web";
    inherit (finalAttrs) version src;

    sourceRoot = "${finalAttrs.src.name}/web";

    nativeBuildInputs = [ bun ];

    configurePhase = ''
      runHook preConfigure
      cp -R ${finalAttrs.passthru.node_modules} node_modules
      chmod -R u+w node_modules
      runHook postConfigure
    '';

    # Direct entry avoids vite's `#!/usr/bin/env node` launcher.
    buildPhase = ''
      runHook preBuild
      bun --bun node_modules/vite/bin/vite.js build
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      cp -R dist $out
      runHook postInstall
    '';
  };

  meta = {
    description = "Local-first archive and search for email, chat, meetings and calendars";
    homepage = "https://github.com/kenn-io/msgvault";
    changelog = "https://github.com/kenn-io/msgvault/blob/v${finalAttrs.version}/docs/changelog.md";
    license = lib.licenses.mit;
    mainProgram = "msgvault";
    platforms = [
      "aarch64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
  };
})
