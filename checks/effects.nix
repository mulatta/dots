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
