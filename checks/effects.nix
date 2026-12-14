{ inputs, ... }:
_args:
let
  pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
  nixbotEffects = inputs.nixbot.lib.effects { inherit pkgs; };

  mkRepoEffect =
    name:
    {
      extraInputs ? [ ],
      extraSecrets ? { },
      checkout ? false,
    }:
    script:
    nixbotEffects.mkEffect {
      name = "effect-${name}";
      inherit checkout;
      inputs = [
        pkgs.gh
        pkgs.git
        pkgs.jq
        pkgs.nix
        pkgs.openssh
      ]
      ++ extraInputs;
      secretsMap = {
        git.type = "GitToken";
      }
      // extraSecrets;
      effectScript = ''
        set -euo pipefail
        export NIX_CONFIG="experimental-features = nix-command flakes"
        token=$(jq -r '.git.data.token' "$HERCULES_CI_SECRETS_JSON")
        export GH_TOKEN="$token"
        git config --global user.name "dots-nixbot"
        git config --global user.email "dots-nixbot@users.noreply.github.com"
        git config --global safe.directory '*'
        ${if checkout then ''cd "$NIXBOT_EFFECT_CHECKOUT"'' else "exit 1"}
        ${script}
      '';
    };
in
{
  onSchedule.update-submodules = {
    when = {
      hour = 2;
      minute = 51;
    };
    outputs.effects.update-submodules = mkRepoEffect "update-submodules" { checkout = true; } ''
      git submodule update --init --recursive
      git submodule update --recursive --remote
      if git diff --quiet; then
        echo "no submodule changes"
        exit 0
      fi

      branch=update-submodules
      git checkout -b "$branch"
      git commit -am "Update submodules"
      git push -f origin "$branch"
      if [ "$(gh pr list --head "$branch" --state open --json number --jq length)" -eq 0 ]; then
        gh pr create --head "$branch" \
          --title "Update submodules" \
          --body "Update pinned upstream submodules." \
          --label auto-merge
      fi
    '';
  };

  onSchedule.update-nixpkgs = {
    # rebase-fork.yml is scheduled for Sunday but GitHub starts it hours late.
    when = {
      dayOfWeek = [ "Mon" ];
      hour = 0;
      minute = 0;
    };
    outputs.effects.update-nixpkgs = mkRepoEffect "update-nixpkgs" { checkout = true; } ''
      nix flake update nixpkgs
      if git diff --quiet flake.lock; then
        echo "nixpkgs is current"
        exit 0
      fi

      branch=update-nixpkgs
      git checkout -B "$branch"
      git commit -m "flake: update nixpkgs" flake.lock
      git push -f origin "$branch"
      if [ "$(gh pr list --head "$branch" --state open --json number --jq length)" -eq 0 ]; then
        gh pr create --head "$branch" \
          --title "flake: update nixpkgs" \
          --body "Move nixpkgs to the current tip of the fork, which rebase-fork.yml rebases onto nixos-unstable every week." \
          --label dependencies
      fi
    '';
  };

  onSchedule.update-inputs = {
    when = {
      dayOfWeek = [ "Mon" ];
      hour = 1;
      minute = 0;
    };
    outputs.effects.update-inputs =
      mkRepoEffect "update-inputs"
        {
          checkout = true;
          extraInputs = [ inputs.self.packages.x86_64-linux.updater ];
        }
        ''
          updater --inputs
        '';
  };

  onSchedule.update-packages = {
    when = {
      hour = 19;
      minute = 0;
    };
    outputs.effects.update-packages =
      mkRepoEffect "update-packages"
        {
          checkout = true;
          extraInputs = [ inputs.self.packages.x86_64-linux.updater ];
        }
        ''
          updater --pr
        '';
  };
}
