# From a host's push to a search through the relays.
{ self }:
{ pkgs, ... }:
let
  sshKeys = import "${pkgs.path}/nixos/tests/ssh-keys.nix" pkgs;

  # agentsview files a session with one user turn as one-shot and hides it from listings.
  session = pkgs.writeText "session.jsonl" ''
    {"type":"user","timestamp":"2024-01-01T10:00:00Z","message":{"content":"fix the login bug"},"cwd":"/home/alice/.worktrees/sample-app/feat-x"}
    {"type":"assistant","timestamp":"2024-01-01T10:00:05Z","message":{"model":"claude-sonnet-4-20250514","content":[{"type":"text","text":"로그인 오류를 고쳤습니다."}]}}
    {"type":"user","timestamp":"2024-01-01T10:05:00Z","message":{"content":"Thanks"},"cwd":"/home/alice/.worktrees/sample-app/feat-x"}
    {"type":"assistant","timestamp":"2024-01-01T10:05:05Z","message":{"model":"claude-sonnet-4-20250514","content":[{"type":"text","text":"Done."}]}}
  '';

  pushHome = self.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    modules = [
      ../../home-manager/modules/agentsview-push.nix
      {
        home.username = "alice";
        home.homeDirectory = "/home/alice";
        home.stateVersion = "25.05";
        home.enableNixpkgsReleaseCheck = false;
        services.agentsview-push = {
          enable = true;
          target = "localhost";
          hostKey = sshKeys.snakeOilEd25519PublicKey;
        };
      }
    ];
  };
  push = toString pushHome.config.systemd.user.services.agentsview-push.Service.ExecStart;
in
{
  name = "agentsview";

  node.specialArgs = { inherit self; };

  nodes.machine = {
    imports = [ ./default.nix ];

    users.users.alice.isNormalUser = true;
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

    services.agentsview = {
      enable = true;
      authTokenFile = pkgs.writeText "token" "api-token";
      settings.public_url = "https://agentsview.example";
      hosts.laptop = {
        publicKey = sshKeys.snakeOilPublicKey;
        worktrees = "/home/alice/.worktrees";
      };
      relay = {
        enable = true;
        listen = [
          {
            addr = "127.0.0.1";
            port = 9122;
          }
        ];
        allow = [ "127.0.0.1" ];
        authHeaderFile = pkgs.writeText "nginx-auth.conf" ''
          proxy_set_header Authorization "Bearer api-token";
        '';
      };
      mcp = {
        enable = true;
        authTokenFile = pkgs.writeText "mcp-token" "mcp-token";
        listen = [
          {
            addr = "127.0.0.1";
            port = 9123;
          }
        ];
        allow = [ "127.0.0.1" ];
      };
    };
  };

  testScript = ''
    import json

    api = "http://127.0.0.1:8080/api/v1"
    relay = "http://127.0.0.1:9122/api/v1"
    mcp = "http://machine.example:9123/ --resolve machine.example:9123:127.0.0.1"
    initialize = json.dumps({
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                   "clientInfo": {"name": "test", "version": "0"}},
    })


    def status(args):
        return machine.succeed(f"curl -s -o /dev/null -w '%{{http_code}}' {args}").strip()


    def mcp_status(token, args=""):
        return status(
            f"{mcp} {args} -H 'Authorization: Bearer {token}' -H 'Content-Type: application/json'"
            f" -H 'Accept: application/json, text/event-stream' -d '{initialize}'"
        )


    machine.wait_for_unit("sshd.service")
    machine.wait_for_unit("nginx.service")
    machine.wait_for_unit("agentsview-worktree-mappings.service")
    machine.wait_for_open_port(8085)
    machine.succeed(
        "install -D -m 0600 ${sshKeys.snakeOilPrivateKey} /home/alice/.local/state/agentsview-push/id_ed25519",
        "install -D ${session} /home/alice/.claude/projects/sample/s1.jsonl",
        "chown -R alice /home/alice",
    )

    with subtest("a pushed session is searchable and filed under its repository"):
        machine.succeed("su alice -c ${push}")
        machine.wait_until_succeeds(
            f"curl -sf {relay}/search -G --data-urlencode q=오류 | grep '\"count\":[1-9]'", timeout=120
        )
        [session] = json.loads(machine.succeed(f"curl -sf {relay}/sessions"))["sessions"]
        assert session["project"] == "sample_app", session

    with subtest("a host key opens no shell"):
        ssh = "ssh -i /home/alice/.local/state/agentsview-push/id_ed25519 -o StrictHostKeyChecking=no"
        machine.fail(f"su alice -c '{ssh} agentsview-inbox@localhost id'")

    with subtest("the API needs its token"):
        assert status(f"{api}/sessions") == "401"

    with subtest("the relay serves its peers and the public origin"):
        assert status(f"{relay}/sessions -H 'Origin: https://agentsview.example'") == "200"
        assert status(f"{relay}/sessions -H 'Origin: https://evil.example'") == "403"
        assert status(f"{relay}/sessions --interface 127.0.0.2") == "403"

    with subtest("the MCP relay serves its peers with the MCP token"):
        assert mcp_status("mcp-token") == "200"
        assert mcp_status("api-token") == "401"
        assert status(mcp) == "401"
        assert mcp_status("mcp-token", "--interface 127.0.0.2") == "403"
        assert status(f"{api}/sessions -H 'Authorization: Bearer mcp-token'") == "401"

    with subtest("a restart keeps the generated keys"):
        secret = machine.succeed("grep cursor_secret /var/lib/agentsview/config.toml")
        machine.succeed("systemctl restart agentsview.service")
        machine.wait_for_open_port(8080, timeout=60)
        assert machine.succeed("grep cursor_secret /var/lib/agentsview/config.toml") == secret
  '';
}
