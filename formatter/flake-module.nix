{ inputs, ... }:
{
  imports = [ inputs.treefmt-nix.flakeModule ];

  perSystem =
    {
      pkgs,
      lib,
      inputs',
      ...
    }:
    let
      # Stow commands have no extension; select by interpreter, not filename.
      shebangs = lib.mapAttrs (
        name: _: builtins.head (lib.splitString "\n" (builtins.readFile (../home/bin + "/${name}")))
      ) (lib.filterAttrs (_: type: type == "regular") (builtins.readDir ../home/bin));
      pythonShebangs = [ "#!/usr/bin/env python3" ];
      shellShebangs = [
        "#!/usr/bin/env bash"
        "#!/bin/sh"
      ];
      unchecked = lib.attrNames (
        lib.filterAttrs (_: shebang: !builtins.elem shebang (pythonShebangs ++ shellShebangs)) shebangs
      );
      scriptsFor =
        interpreters:
        lib.throwIf (unchecked != [ ])
          ''
            No formatter or linter would check home/bin/${lib.concatStringsSep ", home/bin/" unchecked}.
            The first line must be exactly one of: ${
              lib.concatStringsSep ", " (pythonShebangs ++ shellShebangs)
            }
          ''
          (
            lib.mapAttrsToList (name: _: "home/bin/${name}") (
              lib.filterAttrs (_: shebang: builtins.elem shebang interpreters) shebangs
            )
          );
      pythonScripts = scriptsFor pythonShebangs;
      shellScripts = scriptsFor shellShebangs;
      clan = inputs'.clan-core.packages.clan-cli;
      # ty resolves imports against one interpreter, so it carries every script's dependencies.
      tyPython = pkgs.python3.withPackages (ps: [
        ps.click
        ps.django
        ps.icalendar
        ps.invoke
        ps.miniflux
        ps.psycopg
        ps.pytest
        ps.python-dateutil
        ps.pytz
        ps.pyyaml
        ps.types-pytz
        (ps.toPythonModule pkgs.todoman)
      ]);
    in
    {
      treefmt = {
        # Worktrees use a .git file, so anchor formatting on the flake root.
        projectRootFile = "flake.nix";

        programs.keep-sorted.enable = true;
        programs.terraform.enable = true;
        programs.yamlfmt.enable = true;
        programs.deadnix.enable = true;
        programs.nixfmt.enable = true;
        programs.ruff-format.enable = true;
        programs.ruff-check.enable = true;
        programs.shfmt = {
          enable = true;
          indent_size = 2;
        };
        programs.taplo = {
          enable = true;
          excludes = [
            "**/.direnv/**"
            "**/result/**"
          ];
        };
        programs.rustfmt.enable = true;
        programs.shellcheck.enable = true;

        # Limit source formatting to maintained integrations; YAML uses yamlfmt.
        programs.prettier = {
          enable = true;
          includes = [
            "*.json"
            "*.jsonc"
            "*.md"
            "*.markdown"
            "packages/**/*.ts"
            "packages/**/*.mjs"
            "machines/**/*.js"
            "machines/**/*.css"
          ];
        };

        settings.formatter = {
          ruff-format.includes = pythonScripts;
          ruff-check.includes = pythonScripts;
          shfmt.includes = shellScripts;
          shellcheck.includes = shellScripts;
          shellcheck.options = [
            "--external-sources"
            "--source-path=SCRIPTDIR"
          ];

          # ruff-isort: organize imports before ruff-format.
          ruff-isort = {
            command = lib.getExe pkgs.ruff;
            options = [
              "check"
              "--fix"
              "--select"
              "I"
              "--unsafe-fixes"
            ];
            includes = [
              "*.py"
              "*.pyi"
            ]
            ++ pythonScripts;
            priority = 1; # run before ruff format
          };

          ty = {
            command = lib.getExe pkgs.ty;
            options = [
              "check"
              "--python"
              "${tyPython}/bin/python3"
              "--extra-search-path"
              "packages/rbw-pinentry/src"
              "--extra-search-path"
              "packages/rbw-session/src"
              "--extra-search-path"
              "${pkgs.paperless-ngx}/lib/paperless-ngx/src"
              "--extra-search-path"
              "${clan}/${clan.pythonRuntime.sitePackages}"
            ];
            includes = [
              "*.py"
              "*.pyi"
            ]
            ++ pythonScripts;
          };
        };

        settings.global.excludes = [
          "**/.direnv/**"
          "**/secrets.yaml"
          "**/secrets.yml"
          # Chromium's vendored OSC 52 helper retains its upstream shell style.
          "home/bin/osc52"
          # pi rewrites this on every run with its own style
          "home/.pi/**"
          # vendored pnpm lockfiles are generated; yamlfmt churns them
          "**/pnpm-lock.yaml"
        ];
      };
    };
}
