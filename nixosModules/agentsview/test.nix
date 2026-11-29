{
  pkgs,
  self,
}:

let
  token = "agentsview-test-token";
  inbox = "/var/lib/agentsview-inbox";

  # agentsview files a session with one user turn as one-shot and hides it from listings.
  claude = pkgs.writeText "claude.jsonl" ''
    {"type":"user","timestamp":"2024-01-01T10:00:00Z","message":{"content":"claudemarker fix the login bug"},"cwd":"/tmp"}
    {"type":"assistant","timestamp":"2024-01-01T10:00:05Z","message":{"model":"claude-sonnet-4-20250514","content":[{"type":"text","text":"Looking at the auth module."}]}}
    {"type":"user","timestamp":"2024-01-01T10:05:00Z","message":{"content":"That looks right"}}
    {"type":"assistant","timestamp":"2024-01-01T10:05:05Z","message":{"model":"claude-sonnet-4-20250514","content":[{"type":"text","text":"로그인 오류를 고쳤습니다."}]}}
  '';

  codex =
    id: marker:
    pkgs.writeText "codex-${id}.jsonl" ''
      {"payload":{"cwd":"/tmp","id":"${id}","originator":"user"},"timestamp":"2024-01-01T10:00:00Z","type":"session_meta"}
      {"payload":{"content":[{"text":"${marker} add rate limiting","type":"input_text"}],"role":"user"},"timestamp":"2024-01-01T10:00:01Z","type":"response_item"}
      {"payload":{"content":[{"text":"Adding it.","type":"output_text"}],"role":"assistant"},"timestamp":"2024-01-01T10:00:05Z","type":"response_item"}
      {"payload":{"content":[{"text":"Thanks","type":"input_text"}],"role":"user"},"timestamp":"2024-01-01T10:01:00Z","type":"response_item"}
      {"payload":{"content":[{"text":"Done.","type":"output_text"}],"role":"assistant"},"timestamp":"2024-01-01T10:01:05Z","type":"response_item"}
    '';

  pi = pkgs.writeText "pi.jsonl" ''
    {"type":"session","version":3,"id":"pi-session","timestamp":"2025-01-01T10:00:00Z","cwd":"/tmp"}
    {"type":"message","id":"e1","parentId":null,"timestamp":"2025-01-01T10:00:01Z","message":{"role":"user","content":[{"type":"text","text":"pimarker fix the build"}],"timestamp":1735725601000}}
    {"type":"message","id":"e2","parentId":"e1","timestamp":"2025-01-01T10:00:02Z","message":{"role":"assistant","content":[{"type":"text","text":"Fixing it."}],"model":"claude-opus-4-5","provider":"anthropic","timestamp":1735725602000}}
    {"type":"message","id":"e3","parentId":"e2","timestamp":"2025-01-01T10:00:03Z","message":{"role":"user","content":[{"type":"text","text":"Thanks"}],"timestamp":1735725603000}}
    {"type":"message","id":"e4","parentId":"e3","timestamp":"2025-01-01T10:00:04Z","message":{"role":"assistant","content":[{"type":"text","text":"Done."}],"model":"claude-opus-4-5","provider":"anthropic","timestamp":1735725604000}}
  '';

  sessions = {
    ".claude/projects/-tmp/s1.jsonl" = claude;
    ".codex/sessions/2024/01/01/rollout-2024-01-01T10-00-00-codex-live.jsonl" =
      codex "codex-live" "codexlivemarker";
    ".codex/archived_sessions/rollout-2024-01-01T10-00-00-codex-archived.jsonl" =
      codex "codex-archived" "codexarchivedmarker";
    ".pi/agent/sessions/--tmp--/2025-01-01T10-00-00-000Z_pi-session.jsonl" = pi;
  };

  sshKeys = import "${pkgs.path}/nixos/tests/ssh-keys.nix" pkgs;

  pushHome = self.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = { inherit self; };
    modules = [
      ../../home-manager/modules/agentsview-push.nix
      {
        home.username = "alice";
        home.homeDirectory = "/home/alice";
        home.stateVersion = "25.05";
        home.enableNixpkgsReleaseCheck = false;
        services.agentsview-push = {
          enable = true;
          target = "collector";
          hostKey = sshKeys.snakeOilEd25519PublicKey;
        };
      }
    ];
  };
  push = toString pushHome.config.systemd.user.services.agentsview-push.Service.ExecStart;
in
pkgs.testers.runNixOSTest {
  name = "agentsview";

  node.specialArgs = { inherit self; };

  nodes.collector = {
    imports = [ ./default.nix ];

    services.openssh = {
      enable = true;
      hostKeys = [
        {
          path = "/etc/ssh/test_host_ed25519_key";
          type = "ed25519";
        }
      ];
    };
    environment.etc."ssh/test_host_ed25519_key" = {
      source = sshKeys.snakeOilEd25519PrivateKey;
      mode = "0600";
    };
    networking.firewall.allowedTCPPorts = [ 8080 ];

    services.agentsview = {
      enable = true;
      host = "0.0.0.0";
      authTokenFile = pkgs.writeText "token" token;
      hosts = {
        hosta.publicKey = sshKeys.snakeOilPublicKey;
        hostb.publicKey = sshKeys.snakeOilEd25519PublicKey;
      };
    };
  };

  nodes.client = {
    users.users.alice.isNormalUser = true;
    environment.systemPackages = [ pkgs.rsync ];
  };

  testScript = ''
    import json
    import shlex
    from datetime import timedelta

    start_all()
    collector.wait_for_unit("sshd.service")
    collector.wait_for_unit("agentsview.service")
    collector.wait_for_open_port(8080)

    client.succeed(
        "install -d -m 0700 -o alice /home/alice/.ssh",
        "install -D -m 0600 -o alice ${sshKeys.snakeOilPrivateKey} /home/alice/.local/state/agentsview-push/id_ed25519",
        "install -m 0600 -o alice ${sshKeys.snakeOilEd25519PrivateKey} /home/alice/.ssh/b",
        ${
          pkgs.lib.concatMapStringsSep ",\n        " (
            path: ''"install -D -m 0600 ${sessions.${path}} /home/alice/${path}"''
          ) (builtins.attrNames sessions)
        },
        "chown -R alice /home/alice",
    )

    ssh = "ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes"

    def push(key, src, dest=""):
        return "su alice -c " + shlex.quote(
            f"cd && rsync -aR --delay-updates --chmod=D2750,F0640"
            f" -e '{ssh} -i ~/.ssh/{key}' {src} agentsview-inbox@collector:{dest}"
        )

    api = "curl -sf -H 'Authorization: Bearer ${token}' http://127.0.0.1:8080/api/v1"

    def search(query):
        return json.loads(collector.succeed(
            f"{api}/search -G --data-urlencode " + shlex.quote(f"q={query}")
        ))["count"]

    with subtest("the API requires the configured token"):
        collector.fail("curl -sf http://127.0.0.1:8080/api/v1/sessions")
        collector.succeed(f"{api}/sessions")

    with subtest("every session root the home-manager push sends reaches the archive"):
        client.succeed("su alice -c ${push}")
        for marker in ["claudemarker", "codexlivemarker", "codexarchivedmarker", "pimarker"]:
            collector.wait_until_succeeds(
                f"{api}/search -G --data-urlencode q={marker} | grep -q '\"count\":[1-9]'",
                timeout=timedelta(minutes=2),
            )

    with subtest("pushed sessions carry the pushing host's machine key"):
        listed = json.loads(collector.succeed(f"{api}/sessions"))["sessions"]
        machine_keys = {s["machine"] for s in listed}
        assert machine_keys == {"${builtins.hashString "md5" "hosta"}"}, listed

    with subtest("korean text inside a word is searchable"):
        assert search("오류") > 0

    with subtest("a host key opens no shell"):
        status, out = client.execute(
            "su alice -c " + shlex.quote(
                f"{ssh} -i ~/.local/state/agentsview-push/id_ed25519 agentsview-inbox@collector id 2>&1"
            )
        )
        assert status != 0 and "uid=" not in out, (status, out)

    with subtest("a host key writes only below its own inbox"):
        client.succeed("su alice -c 'echo evil > /tmp/evil'")
        for dest in ["../hosta/evil", "${inbox}/hosta/evil", "/var/lib/agentsview/evil"]:
            client.execute(push("b", "/tmp/evil", dest))
        collector.fail("find ${inbox}/hosta /var/lib/agentsview -name evil | grep -q .")

    with subtest("managed settings merge without dropping generated keys"):
        config = "${pkgs.remarshal}/bin/remarshal -f toml -t json /var/lib/agentsview/config.toml"
        before = json.loads(collector.succeed(config))
        assert len(before["session_sources"]) == 8, before
        assert before.get("cursor_secret"), before

        collector.systemctl("restart agentsview.service")
        collector.wait_for_open_port(8080)
        after = json.loads(collector.succeed(config))
        assert after["cursor_secret"] == before["cursor_secret"], (before, after)
  '';
}
