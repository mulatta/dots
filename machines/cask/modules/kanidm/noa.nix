{
  config,
  lib,
  pkgs,
  ...
}:
let
  kanidm = config.services.kanidm;

  setPassword = pkgs.writeShellApplication {
    name = "kanidm-noa-password";
    runtimeInputs = [
      kanidm.package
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

      jq -n --rawfile password "$CREDENTIALS_DIRECTORY/password" '{value: $password}' |
        api -o /dev/null -H @headers -X PUT --json @- "$url/v1/person/noa/_unix/_credential"
    '';
  };
in
{
  services.kanidm.provision.persons.noa = {
    displayName = "Noa";
    mailAddresses = [ "noa@mulatta.io" ];
    enableUnix = true;
  };

  clan.core.vars.generators.noa-password = {
    share = true;
    files.password = {
      secret = true;
      restartUnits = [ "kanidm-noa-password.service" ];
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      openssl rand -base64 32 | tr -d '\n' > "$out/password"
    '';
  };

  systemd.services.kanidm-noa-password = {
    description = "Set the Kanidm POSIX password of noa";
    requires = [ "kanidm.service" ];
    after = [ "kanidm.service" ];
    partOf = [ "kanidm.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "kanidm";
      Group = "kanidm";
      RuntimeDirectory = "kanidm-noa-password";
      RuntimeDirectoryMode = "0700";
      LoadCredential = "password:${config.clan.core.vars.generators.noa-password.files.password.path}";
      ExecStart = lib.getExe setPassword;
    };
  };
}
