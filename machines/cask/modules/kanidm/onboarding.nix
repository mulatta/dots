{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.kanidm;
  inherit (cfg.provision) groups;

  membersOf =
    group:
    lib.unique (
      lib.concatMap (m: if groups ? ${m} then membersOf m else [ m ]) groups.${group}.members
    );

  people = membersOf "people";

  # A reset link mailed to an admin would turn mailbox access into admin access.
  onboarded = lib.subtractLists (membersOf "admins") people;
in
{
  clan.core.vars.generators.kanidm-onboarding = {
    files.token.secret = true;
    prompts.token = {
      description = "Kanidm API token for onboarding: service-account create onboarding, group add-members idm_service_desk onboarding, api-token generate onboarding --readwrite";
      type = "hidden";
    };
    script = ''
      cp "$prompts/token" "$out/token"
    '';
  };

  # Kanidm's self-service recovery cannot exclude admins, so it stays off.
  systemd.services.kanidm-onboarding = {
    description = "Mail initial Kanidm credential reset links to people";
    after = [ "kanidm.service" ];
    requires = [ "kanidm.service" ];
    wantedBy = [ "kanidm.service" ];
    path = [ pkgs.curl ];
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      StateDirectory = "kanidm-onboarding";
      LoadCredential = "token:${config.clan.core.vars.generators.kanidm-onboarding.files.token.path}";
    };
    script = ''
      set -euo pipefail
      failed=0
      for name in ${lib.escapeShellArgs onboarded}; do
        marker="$STATE_DIRECTORY/$name"
        [ -e "$marker" ] && continue
        # 86400 s is Kanidm's maximum TTL; the header file keeps the token out of argv.
        if curl --silent --show-error --fail-with-body \
          -H @<(printf 'Authorization: Bearer %s\n' "$(< "$CREDENTIALS_DIRECTORY/token")") \
          -H 'Content-Type: application/json' \
          --data '{"ttl": 86400}' \
          "${cfg.server.settings.origin}/v1/person/$name/_credential/_update_intent_send"; then
          touch "$marker"
          echo "Queued credential reset mail for $name"
        else
          echo "Failed to queue credential reset mail for $name" >&2
          failed=1
        fi
      done
      exit "$failed"
    '';
  };
}
