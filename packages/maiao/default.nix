{
  lib,
  buildGoModule,
  fetchFromGitHub,
  installAgentSkills,
  installShellFiles,
  stdenv,
}:

buildGoModule (finalAttrs: {
  pname = "maiao";
  version = "1.9.0";

  src = fetchFromGitHub {
    owner = "runetes";
    repo = "maiao";
    tag = "maiao-v${finalAttrs.version}";
    hash = "sha256-b6n2Zeq4UontB56OswVBJ+Zo2SjVwl+h9rJMul76zLc=";
  };

  vendorHash = "sha256-O3f5ctKezb3DLto448d8TnhVU/KqyA5kVntEvHJl90Y=";

  overrideModAttrs = oldAttrs: {
    nativeBuildInputs = lib.remove installShellFiles (
      lib.remove installAgentSkills oldAttrs.nativeBuildInputs
    );
    preInstall = null;
    postInstall = null;
  };

  subPackages = [ "cmd/maiao" ];

  ldflags = [
    "-s"
    "-w"
    "-X github.com/runetes/maiao/pkg/version.Version=${finalAttrs.version}"
  ];

  nativeBuildInputs = [
    installAgentSkills
    installShellFiles
  ];
  dontInstallAgentSkills = true;

  preInstall = ''
    installSkill skills/maiao/skills/git-review
  '';

  # Upstream ships the binary as git-review so it works as `git review`.
  postInstall = ''
    mv $out/bin/maiao $out/bin/git-review
  ''
  + lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    installShellCompletion --cmd git-review \
      --bash <($out/bin/git-review completion bash) \
      --fish <($out/bin/git-review completion fish) \
      --zsh <($out/bin/git-review completion zsh)
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    $out/bin/git-review version | grep -q "^${finalAttrs.version}$"
    test -f "$out/share/skills/maiao/git-review/SKILL.md"
    test -f "$out/share/skills/maiao/git-review/operations.md"
  '';

  meta = {
    description = "Seamless GitHub PR management from the command-line (stacked PRs)";
    homepage = "https://github.com/runetes/maiao";
    license = lib.licenses.mit;
    mainProgram = "git-review";
  };
})
