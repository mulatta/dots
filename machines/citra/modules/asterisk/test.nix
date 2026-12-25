{ pkgs, lib, ... }:
let
  pjsip = (pkgs.pjsip.override { pythonSupport = false; }).overrideAttrs (old: {
    buildInputs = old.buildInputs ++ [ pkgs.libopus ];
  });
  python = lib.getExe pkgs.python3;
  passwords = {
    mac = "fake-mac-password";
    iphone = "fake-iphone-password";
  };
in
{
  name = "asterisk";
  globalTimeout = 300;

  nodes.pbx = {
    imports = [ ./default.nix ];

    options = {
      clan.core.vars.generators = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule { freeformType = lib.types.attrsOf lib.types.anything; }
        );
      };
    };

    config = {
      clan.core.vars.generators = lib.mapAttrs' (
        name: _: lib.nameValuePair "asterisk-${name}" { files.auth.path = "/run/vars/${name}"; }
      ) passwords;
      systemd.tmpfiles.rules = lib.mapAttrsToList (
        name: password: "f /run/vars/${name} 0400 root root - password=${password}\\n"
      ) passwords;

      networking.nftables.enable = true;
      virtualisation.vlans = [ ];
      virtualisation.interfaces = {
        tailscale0.vlan = 1;
        lan.vlan = 2;
      };
      networking.interfaces.tailscale0.ipv4.addresses = [
        {
          address = "100.64.0.1";
          prefixLength = 24;
        }
      ];
      networking.interfaces.lan.ipv4.addresses = [
        {
          address = "192.168.9.1";
          prefixLength = 24;
        }
      ];

      systemd.services.echo = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          ExecStart = "${python} ${./test/echo.py} 127.0.0.1 9092 /var/lib/echo";
          StateDirectory = "echo";
        };
      };
    };
  };

  nodes.phone = {
    virtualisation.vlans = [ ];
    virtualisation.interfaces = {
      tailnet.vlan = 1;
      lan.vlan = 2;
    };
    networking.interfaces.tailnet.ipv4.addresses = [
      {
        address = "100.64.0.2";
        prefixLength = 24;
      }
    ];
    networking.interfaces.lan.ipv4.addresses = [
      {
        address = "192.168.9.2";
        prefixLength = 24;
      }
    ];
    networking.firewall.enable = false;
    environment.systemPackages = [
      pjsip
      pkgs.python3
      pkgs.netcat
    ];
  };

  testScript = ''
    import json

    passwords = json.loads('${builtins.toJSON passwords}')
    port = 5100


    def dial(name, to="100", user="201", password=passwords["mac"], seconds=2):
        global port
        port += 10
        login = f"--registrar='sip:100.64.0.1;transport=tcp' --realm='*' --username={user} --password={password}" if password else ""
        phone.succeed(
            f"((sleep {seconds}; echo '#'; echo 7; sleep 1; echo h; sleep 1; echo q; sleep 1)"
            f" | timeout {seconds + 8} pjsua --null-audio --clock-rate=16000 --local-port={port} --no-udp"
            f" --id=sip:{user}@100.64.0.1 {login} --dis-codec='*' --add-codec=opus"
            f" --play-file=/tmp/tone.wav --auto-play --rec-file=/tmp/{name}.wav --auto-rec"
            f" 'sip:{to}@100.64.0.1;transport=tcp'; touch /tmp/{name}.done) > /tmp/{name}.log 2>&1 &"
        )


    def log_of(name):
        phone.wait_for_file(f"/tmp/{name}.done", timeout=30)
        return phone.succeed(f"cat /tmp/{name}.log")


    def wait_for_calls(count, timeout):
        pbx.wait_until_succeeds(
            f"asterisk -C /etc/asterisk/asterisk.conf -rx 'core show channels count' | grep -q '^{count} active call'",
            timeout=timeout,
        )


    start_all()
    pbx.wait_for_unit("asterisk.service")
    pbx.wait_for_open_port(5060)
    pbx.wait_for_open_port(9092)
    phone.wait_for_unit("multi-user.target")
    phone.succeed("python3 ${./test/tone.py} make /tmp/tone.wav")

    with subtest("100 carries 16 kHz sound both ways, and digits"):
        dial("call", seconds=5)
        log_of("call")
        phone.succeed("python3 ${./test/tone.py} check /tmp/call.wav >&2")
        pbx.wait_for_file("/var/lib/echo/1.json")
        pbx.succeed("${python} ${./test/tone.py} check /var/lib/echo/1.raw >&2")
        summary = json.loads(pbx.succeed("cat /var/lib/echo/1.json"))
        assert summary == {"kinds": [0x12], "digits": "7"}, summary

    dial("vanished", user="202", password=passwords["iphone"], seconds=30)
    wait_for_calls(1, timeout=20)
    phone.succeed("pkill -9 pjsua")

    with subtest("no other caller, number, or interface is let in"):
        dial("wrong-password", password="wrong")
        dial("no-password", password=None)
        dial("phone-number", to="01000000000")
        for name, status in [("wrong-password", 401), ("no-password", 401), ("phone-number", 404)]:
            log = log_of(name)
            assert "CONFIRMED" not in log and f"reason={status}" in log, log
        phone.succeed("nc -z -w 3 100.64.0.1 5060")
        phone.fail("nc -z -w 3 192.168.9.1 5060")

    with subtest("a phone that vanished frees the line"):
        wait_for_calls(0, timeout=90)
  '';
}
