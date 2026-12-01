{
  config,
  lib,
  pkgs,
  ...
}:
let
  baseUrl = "http://${lib.head config.services.stalwart.settings.server.listener.http.bind}";
  adminPasswordFile = config.clan.core.vars.generators.stalwart-admin.files."password".path;

  scripts = pkgs.runCommand "stalwart-provision-scripts" { } ''
    install -D -m 0444 ${./stalwart_api.py} "$out/stalwart_api.py"
    install -D -m 0555 ${./provision.py} "$out/provision.py"
  '';

  resources = pkgs.writeText "stalwart-resources.json" (builtins.toJSON (import ./resources.nix));
in
{
  # Stalwart stores domains, OAuth clients, and mailbox sharing in its own
  # database, so they are reconciled after every deployment and after any
  # database restore. Identities live in Kanidm and are never touched here.
  systemd.services.stalwart-provision = {
    description = "Reconcile declarative Stalwart control-plane resources";
    # Propagate Stalwart restarts so database restores also reconcile resources.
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
