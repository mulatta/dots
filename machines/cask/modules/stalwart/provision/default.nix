{
  config,
  lib,
  pkgs,
  ...
}:
let
  baseUrl = "http://${lib.head config.services.stalwart.settings.server.listener.http.bind}";
  adminPasswordFile = config.clan.core.vars.generators.stalwart-admin.files."password".path;

  resources = pkgs.writeText "stalwart-resources.json" (builtins.toJSON (import ./resources.nix));

  scripts = pkgs.runCommand "stalwart-provision-scripts" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    install -D -m 0444 ${./stalwart_api.py} "$out/stalwart_api.py"
    install -D -m 0555 ${./provision.py} "$out/provision.py"
    export PYTHONPATH="$out"
    python3 -B ${./provision_test.py}
    python3 -B -c 'import sys, pathlib, provision; provision.load_resources(pathlib.Path(sys.argv[1]))' ${resources}
  '';
in
{
  systemd.services.stalwart-provision = {
    description = "Reconcile declarative Stalwart control-plane resources";
    wantedBy = [ "stalwart.service" ];
    requires = [ "stalwart.service" ];
    partOf = [ "stalwart.service" ];
    after = [
      "kanidm.service"
      "stalwart.service"
    ];
    restartTriggers = [
      resources
      scripts
    ];
    serviceConfig = {
      Type = "oneshot";
      # Active oneshots are restarted when deployment changes restartTriggers.
      RemainAfterExit = true;
      User = "stalwart-mail";
      Group = "stalwart-mail";
      LoadCredential = [ "admin-password:${adminPasswordFile}" ];
      ExecStart = ''
        ${pkgs.python3}/bin/python3 ${scripts}/provision.py \
          --base-url ${baseUrl} \
          --admin-password-file %d/admin-password \
          --resources ${resources}
      '';
      TimeoutStartSec = "2min";
      UMask = "0077";
    };
  };
}
