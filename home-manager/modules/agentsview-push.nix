{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  cfg = config.services.agentsview-push;
  stateDir = "${config.xdg.stateHome}/agentsview-push";

  sessionDirs = lib.attrNames (import ../../nixosModules/agentsview/session-dirs.nix);

  knownHosts = pkgs.writeText "agentsview-push-known-hosts" ''
    ${cfg.target} ${cfg.hostKey}
  '';

  push = pkgs.writeShellApplication {
    name = "agentsview-push";
    runtimeInputs = [
      pkgs.openssh
      pkgs.rsync
    ];
    text = ''
      key=${lib.escapeShellArg "${stateDir}/id_ed25519"}
      if [ ! -e "$key" ]; then
        mkdir -p "$(dirname "$key")"
        ssh-keygen -q -t ed25519 -N "" -C agentsview-push -f "$key"
        echo "Register this key for the host under services.agentsview.hosts:"
        cat "$key.pub"
      fi

      cd "$HOME"
      dirs=()
      for dir in ${lib.escapeShellArgs sessionDirs}; do
        if [ -d "$dir" ]; then
          dirs+=("./$dir/")
        fi
      done
      if [ ''${#dirs[@]} -eq 0 ]; then
        exit 0
      fi

      rsync -aR --delay-updates --chmod=D2750,F0640 \
        -e "ssh -i $key -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=${knownHosts}" \
        "''${dirs[@]}" ${lib.escapeShellArg "agentsview-inbox@${cfg.target}:"}
    '';
  };
in
{
  options.services.agentsview-push = {
    enable = lib.mkEnableOption "pushing agent session directories to the agentsview archive";

    target = lib.mkOption {
      type = lib.types.str;
      default = "citra.x";
      description = "Address of the archive host, as this machine reaches it.";
    };

    hostKey = lib.mkOption {
      type = lib.types.str;
      default = lib.fileContents "${self}/vars/per-machine/citra/openssh/ssh.id_ed25519.pub/value";
      defaultText = lib.literalExpression "citra's SSH host key";
      description = "SSH host key the archive host must present.";
    };

    interval = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = "Seconds between pushes.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        systemd.user.services.agentsview-push = {
          Unit.Description = "Push agent sessions to the agentsview archive";
          Service = {
            Type = "oneshot";
            ExecStart = lib.getExe push;
          };
        };
        systemd.user.timers.agentsview-push = {
          Unit.Description = "Push agent sessions to the agentsview archive";
          Timer = {
            OnStartupSec = "1min";
            OnUnitActiveSec = "${toString cfg.interval}s";
          };
          Install.WantedBy = [ "timers.target" ];
        };
      })

      (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
        launchd.enable = true;
        launchd.agents.agentsview-push = {
          enable = true;
          config = {
            ProgramArguments = [ (lib.getExe push) ];
            StartInterval = cfg.interval;
            RunAtLoad = true;
            StandardOutPath = "${config.xdg.stateHome}/agentsview-push.log";
            StandardErrorPath = "${config.xdg.stateHome}/agentsview-push.err";
            EnvironmentVariables.HOME = config.home.homeDirectory;
          };
        };
      })
    ]
  );
}
