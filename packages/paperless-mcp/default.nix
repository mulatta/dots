{
  lib,
  fetchFromGitHub,
  buildDotnetModule,
  dotnetCorePackages,
}:

buildDotnetModule (finalAttrs: {
  pname = "paperless-mcp";
  version = "0.14.0";

  src = fetchFromGitHub {
    owner = "barryw";
    repo = "PaperlessMCP";
    rev = "v${finalAttrs.version}";
    hash = "sha256-oIh6IIhTQcxkGM4JV0CCu6RZvnHC6fIzH4LkTGtJKwg=";
  };

  projectFile = "PaperlessMCP/PaperlessMCP.csproj";
  testProjectFile = "PaperlessMCP.Tests/PaperlessMCP.Tests.csproj";
  nugetDeps = ./deps.json;
  doCheck = true;

  dotnet-sdk = dotnetCorePackages.sdk_10_0;
  dotnet-runtime = dotnetCorePackages.aspnetcore_10_0;
  dotnetFlags = [ "-p:Version=${finalAttrs.version}" ];

  executables = [ "PaperlessMCP" ];

  meta = {
    description = "Model Context Protocol server for Paperless-ngx";
    homepage = "https://github.com/barryw/PaperlessMCP";
    license = lib.licenses.mit;
    mainProgram = "PaperlessMCP";
    platforms = finalAttrs.dotnet-runtime.meta.platforms;
  };
})
