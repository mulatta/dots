{
  pkgs,
  self,
}:

let
  token = "agentsview-test-token";
  mcpToken = "agentsview-mcp-test-token";
  publicName = "agentsview.example";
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

  worktreeSession = pkgs.writeText "worktree.jsonl" ''
    {"type":"user","timestamp":"2024-01-02T10:00:00Z","message":{"content":"worktreemarker tidy the module"},"cwd":"/home/alice/.worktrees/sample-app/feat-x"}
    {"type":"assistant","timestamp":"2024-01-02T10:00:05Z","message":{"model":"claude-sonnet-4-20250514","content":[{"type":"text","text":"Tidying."}]}}
    {"type":"user","timestamp":"2024-01-02T10:05:00Z","message":{"content":"Thanks"},"cwd":"/home/alice/.worktrees/sample-app/feat-x"}
    {"type":"assistant","timestamp":"2024-01-02T10:05:05Z","message":{"model":"claude-sonnet-4-20250514","content":[{"type":"text","text":"Done."}]}}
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
    ".claude/projects/-home-alice--worktrees-sample-app-feat-x/s2.jsonl" = worktreeSession;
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
      ../../../home-manager/modules/agentsview-push.nix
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

  nodes.collector =
    { nodes, ... }:
    {
      imports = [ ../default.nix ];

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
      networking.firewall.allowedTCPPorts = [
        8080
        9122
        9123
      ];

      services.agentsview = {
        enable = true;
        host = "0.0.0.0";
        authTokenFile = pkgs.writeText "token" token;
        mcp = {
          enable = true;
          authTokenFile = pkgs.writeText "mcp-token" mcpToken;
          listen = [
            {
              addr = "0.0.0.0";
              port = 9123;
            }
          ];
          allow = [ nodes.client.networking.primaryIPAddress ];
        };
        settings.public_url = "https://${publicName}";
        relay = {
          enable = true;
          listen = [
            {
              addr = "0.0.0.0";
              port = 9122;
            }
          ];
          allow = [ "127.0.0.1" ];
          authHeaderFile = pkgs.writeText "nginx-auth.conf" "proxy_set_header Authorization \"Bearer ${token}\";";
        };
        hosts = {
          hosta = {
            publicKey = sshKeys.snakeOilPublicKey;
            worktrees = "/home/alice/.worktrees";
          };
          hostb = {
            publicKey = sshKeys.snakeOilEd25519PublicKey;
            worktrees = "/Users/bob/.worktrees";
          };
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
    collector.wait_for_unit("agentsview-mcp.service")
    collector.wait_for_open_port(8085)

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
        for marker in ["claudemarker", "worktreemarker", "codexlivemarker", "codexarchivedmarker", "pimarker"]:
            collector.wait_until_succeeds(
                f"{api}/search -G --data-urlencode q={marker} | grep -q '\"count\":[1-9]'",
                timeout=timedelta(minutes=2),
            )

    with subtest("pushed sessions carry the pushing host's machine key"):
        listed = json.loads(collector.succeed(f"{api}/sessions"))["sessions"]
        machine_keys = {s["machine"] for s in listed}
        assert machine_keys == {"${builtins.hashString "md5" "hosta"}"}, listed

    hosta = "${builtins.hashString "md5" "hosta"}"
    hostb = "${builtins.hashString "md5" "hostb"}"
    mappings_api = f"{api}/settings/worktree-mappings"

    def mappings(machine):
        return json.loads(collector.succeed(
            f"{mappings_api} -G --data-urlencode machine={machine}"
        ))["mappings"]

    with subtest("each pushing host has its one worktree rule"):
        collector.wait_for_unit("agentsview-worktree-mappings.service")
        for machine, prefix in [(hosta, "/home/alice/.worktrees"), (hostb, "/Users/bob/.worktrees")]:
            [rule] = mappings(machine)
            assert (rule["path_prefix"], rule["pattern"]) == (prefix, "{repo}/*"), rule

    with subtest("a session in a worktree is filed under its repository"):
        listed = json.loads(collector.succeed(f"{api}/sessions"))["sessions"]
        projects = {s["project"] for s in listed}
        assert "sample_app" in projects, projects

    with subtest("rerunning the rules removes others and keeps the one rule"):
        kept = mappings(hosta)[0]["id"]
        stray = json.dumps({"machine": hosta, "path_prefix": "/home/alice/elsewhere", "pattern": "{repo}/*"})
        collector.succeed(f"{mappings_api} -X POST -H 'Content-Type: application/json' -d {shlex.quote(stray)}")
        assert len(mappings(hosta)) == 2
        collector.systemctl("restart agentsview-worktree-mappings.service")
        [rule] = mappings(hosta)
        assert rule["id"] == kept, rule

    def http_code(*args):
        return collector.succeed(
            "curl -s -o /dev/null -w '%{http_code}' " + " ".join(shlex.quote(a) for a in args)
        ).strip()

    with subtest("the relay adds the token and lets only the public origin write"):
        relay = "http://127.0.0.1:9122/api/v1"
        assert http_code(f"{relay}/sessions") == "200"
        assert http_code("-H", "Origin: https://evil.example", f"{relay}/sessions") == "403"

        def write(origin):
            return http_code(
                "-X", "POST", "-H", f"Origin: {origin}", "-H", "Content-Type: application/json",
                "-d", "{}", f"{relay}/settings/worktree-mappings",
            )

        assert write("https://evil.example") == "403"
        assert write("https://${publicName}") != "403"

    with subtest("the relay serves only its allowed peers"):
        client.fail("curl -sf http://collector:9122/api/v1/sessions")

    mcp_url = "http://127.0.0.1:8085/"
    initialize = json.dumps({
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                   "clientInfo": {"name": "test", "version": "0"}},
    })
    mcp_headers = ["-H", "Content-Type: application/json",
                   "-H", "Accept: application/json, text/event-stream"]

    def mcp_call(token, tool, arguments, machine=collector, url=mcp_url):
        auth = ["-H", f"Authorization: Bearer {token}"]
        def post(body, session=None):
            extra = ["-H", f"Mcp-Session-Id: {session}"] if session else []
            return machine.succeed(
                "curl -sf -D - " + " ".join(
                    shlex.quote(a) for a in [*mcp_headers, *auth, *extra, "-d", body, url]
                )
            )
        reply = post(initialize)
        session = next(
            line.split(":", 1)[1].strip() for line in reply.splitlines()
            if line.lower().startswith("mcp-session-id:")
        )
        post(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}), session)
        reply = post(json.dumps({
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": {"name": tool, "arguments": arguments},
        }), session)
        data = next(line[len("data:"):] for line in reply.splitlines() if line.startswith("data:"))
        return json.loads(data)["result"]

    with subtest("the MCP token searches the archive"):
        result = mcp_call("${mcpToken}", "search_sessions", {"query": "claudemarker"})
        assert not result.get("isError"), result
        assert "claudemarker" in json.dumps(result), result

    with subtest("the MCP listener takes only the MCP token"):
        for headers in [[], ["-H", "Authorization: Bearer ${token}"]]:
            assert http_code(*mcp_headers, *headers, "-d", initialize, mcp_url) == "401", headers

    with subtest("the MCP token does not open the API"):
        assert http_code("-H", "Authorization: Bearer ${mcpToken}",
                      "http://127.0.0.1:8080/api/v1/sessions") == "401"

    with subtest("the MCP server refuses a forwarded public Host"):
        assert http_code(*mcp_headers, "-H", "Authorization: Bearer ${mcpToken}",
                      "-H", "Host: citra.x:8085", "-d", initialize, mcp_url) == "403"

    with subtest("an MCP client on another machine searches through the relay"):
        result = mcp_call("${mcpToken}", "search_sessions", {"query": "claudemarker"},
                          machine=client, url="http://collector:9123/")
        assert "claudemarker" in json.dumps(result), result

    with subtest("the MCP relay serves only its allowed clients"):
        assert http_code(*mcp_headers, "-H", "Authorization: Bearer ${mcpToken}",
                         "-d", initialize, "http://collector:9123/") == "403"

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
