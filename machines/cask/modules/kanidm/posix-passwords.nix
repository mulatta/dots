{
  config,
  lib,
  pkgs,
  ...
}:
let
  kanidm = config.services.kanidm;
  vars = config.clan.core.vars.generators;

  passwords = {
    noa = vars.noa-password.files.password.path;
    vaultwarden_notify = vars.vaultwarden-mail.files.password.path;
  };

  setPasswords = pkgs.writeShellApplication {
    name = "kanidm-posix-passwords";
    runtimeInputs = [
      kanidm.package
      pkgs.coreutils
      pkgs.curl
      pkgs.gawk
      pkgs.jq
    ];
    text = ''
      cd "$RUNTIME_DIRECTORY"
      trap 'rm -f headers' EXIT
      url=${kanidm.provision.instanceUrl}
      api() {
        curl --silent --show-error --fail-with-body --insecure "$@"
      }

      IDM_ADMIN_PASSWORD=$(kanidmd scripting recover-account -c /etc/kanidm/server.toml idm_admin | jq -r .output)
      export IDM_ADMIN_PASSWORD

      api -o /dev/null -D - --json '{"step":{"init":"idm_admin"}}' "$url/v1/auth" |
        tr -d '\r' |
        awk -F': ' 'tolower($1) == "x-kanidm-auth-session-id" { print "X-KANIDM-AUTH-SESSION-ID: " $2 }' > headers
      api -o /dev/null -H @headers --json '{"step":{"begin":"password"}}' "$url/v1/auth"
      token=$(jq -n '{step: {cred: {password: env.IDM_ADMIN_PASSWORD}}}' |
        api -H @headers --json @- "$url/v1/auth" |
        jq -er .state.success)
      printf 'Authorization: Bearer %s\n' "$token" >> headers

      for credential in "$CREDENTIALS_DIRECTORY"/*; do
        person=$(basename "$credential")
        jq -n --rawfile password "$credential" '{value: $password}' |
          api -o /dev/null -H @headers -X PUT --json @- "$url/v1/person/$person/_unix/_credential"
      done
    '';
  };
in
{
  systemd.services.kanidm-posix-passwords = {
    description = "Set Kanidm POSIX passwords from clan vars";
    requires = [ "kanidm.service" ];
    after = [ "kanidm.service" ];
    partOf = [ "kanidm.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "kanidm";
      Group = "kanidm";
      RuntimeDirectory = "kanidm-posix-passwords";
      RuntimeDirectoryMode = "0700";
      LoadCredential = lib.mapAttrsToList (person: path: "${person}:${path}") passwords;
      ExecStart = lib.getExe setPasswords;
    };
  };
}
