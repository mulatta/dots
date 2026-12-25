{
  self,
  modules ? ../.,
}:
{ pkgs, ... }:
let
  python = pkgs.python3.withPackages (packages: [ packages.playwright ]);
in
{
  name = "stalwart";

  node.specialArgs = { inherit self; };

  nodes.cask = {
    imports = [ (import ./test/machine.nix { inherit modules; }) ];
    virtualisation = {
      cores = 4;
      memorySize = 6144;
      diskSize = 4096;
    };
    # A cached sign-in goes out of date in seconds, not in an hour.
    specialisation.short-sign-ins.configuration = {
      services.stalwart.settings.oauth.expiry.token = "5s";
    };
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "probe" ''exec ${python}/bin/python3 ${./test/probe.py} "$@"'')
      (pkgs.writeShellScriptBin "browser" ''
        export HOME=/root
        exec ${python}/bin/python3 ${./test/browser.py} "$1" ${pkgs.chromium}/bin/chromium "''${@:2}"
      '')
    ];
  };

  testScript = ''
    import json
    import shlex

    UNIX_PASSWORD = "Quill-orbit-basalt-7392"
    NEW_UNIX_PASSWORD = "Fennel-copper-lantern-5160"
    SERVICE_ACCOUNTS = {
        "noa": ("noa-mail/password", ["noa@mulatta.io"]),
        "gitea_notify": ("gitea-mail/password", ["git@mulatta.io"]),
        "kanidm_notify": ("kanidm-mail-sender-smtp/password", ["idm@mulatta.io"]),
        "vaultwarden_notify": ("vaultwarden-mail/password", ["vaultwarden@mulatta.io"]),
    }


    def run(*command):
        return json.loads(cask.succeed(shlex.join(command)))


    def probe(*command):
        return run("probe", *command)


    def kanidm(command):
        return cask.succeed(f"HOME=/root kanidm {command} -D idm_admin 2>&1")


    def report(claim, observed):
        print(f"R| {claim}: {json.dumps(observed)}")


    def secret(path):
        return cask.succeed(f"cat /run/test-secrets/{path}").strip()


    cask.wait_for_unit("kanidm-posix-passwords.service")
    cask.wait_for_unit("nginx.service")

    with subtest("the directory as the real one was set up by hand"):
        password = probe("idm-admin")
        cask.succeed(f"KANIDM_PASSWORD={password} HOME=/root kanidm login -D idm_admin")
        # The commands of kanidm-stalwart-token.service.
        kanidm("service-account create stalwart_ldap 'Stalwart Mail LDAP' idm_admins")
        kanidm("group add-members idm_people_pii_read stalwart_ldap")
        token = kanidm("service-account api-token generate stalwart_ldap ldap-bind")
        cask.succeed(
            "install -m 600 -o stalwart-mail -g stalwart-mail /dev/null /var/lib/stalwart-mail/kanidm-token",
            f"printf %s {token.strip().splitlines()[-1]} > /var/lib/stalwart-mail/kanidm-token",
        )
        for person in ["seungwon", "mingyu"]:
            probe("unix-password", person, UNIX_PASSWORD)
        for person in ["gitea_notify", "kanidm_notify"]:
            probe("unix-password", person, secret(SERVICE_ACCOUNTS[person][0]))

    with subtest("mail starts"):
        cask.succeed("systemctl reset-failed; systemctl start stalwart.service")
        cask.wait_for_unit("stalwart-provision.service")
        cask.succeed("systemctl start bulwark.service")
        cask.wait_for_open_port(3000, "::1")

    with subtest("a mail user signs in everywhere with the unix password"):
        everywhere = probe("sign-in", "seungwon", UNIX_PASSWORD)
        assert set(everywhere.values()) == {"in"}, everywhere

    with subtest("a person outside mail_users does not"):
        nowhere = probe("sign-in", "mingyu", UNIX_PASSWORD)
        assert "in" not in nowhere.values(), nowhere

    with subtest("the service accounts send mail"):
        for account, (path, addresses) in SERVICE_ACCOUNTS.items():
            sent = probe(
                "send",
                account,
                secret(path),
                addresses[0],
                "seungwon@mulatta.io",
                f"from {account}",
            )
            assert sent == "sent", f"{account}: {sent}"

    with subtest("mail from outside arrives"):
        accepted = probe("deliver", "acme@mulatta.io", "from outside")
        assert accepted == "accepted", accepted
        cask.wait_until_succeeds(
            f"probe subjects seungwon {UNIX_PASSWORD} | grep 'from outside'", timeout=30
        )

    with subtest("the person reads the webmail in a browser"):
        seen = run("browser", "webmail", "today", "seungwon", UNIX_PASSWORD)
        report("webmail", seen)
        assert seen["sign-in page"] == "stalwart.mulatta.io", seen
        assert ["PUT", 200] in seen["refresh"], seen

    with subtest("a changed password stops working, also when its sign-in was cached"):
        cask.succeed(
            "/run/booted-system/specialisation/short-sign-ins/bin/switch-to-configuration test"
        )
        cask.wait_for_unit("stalwart-provision.service")
        before = probe("http-sign-in", "seungwon", UNIX_PASSWORD)
        assert set(before.values()) == {"in"}, before
        probe("idm-admin")
        probe("unix-password", "seungwon", NEW_UNIX_PASSWORD)
        cask.sleep(6)
        new = probe("sign-in", "seungwon", NEW_UNIX_PASSWORD)
        assert set(new.values()) == {"in"}, new
        old = probe("http-sign-in", "seungwon", UNIX_PASSWORD)
        report("the old password", old)
        assert set(old.values()) == {"HTTP 401"}, old

    with subtest("a banned client stays out, whatever address it names"):
        answers = probe("forge-after-ban")
        report("answers to a banned client", answers)
        assert set(answers.values()) == {403}, answers

    cask.copy_from_machine("/tmp/shots")
  '';
}
