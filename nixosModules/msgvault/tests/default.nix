{
  pkgs,
  self,
}:

let
  key = "msgvault-test-key";
  publicName = "msgvault.example";

  message = builtins.toJSON {
    source = {
      identifier = "test-feed";
      display_name = "Test feed";
      account_email = "alice@example.com";
    };
    message = {
      external_id = "entry-1";
      message_type = "feed_item";
      conversation = {
        external_id = "feed";
        title = "Feed";
      };
      sender.name = "Example";
      title = "importmarker release";
      sent_at = "2026-01-01T10:00:00Z";
      body_text = "importmarker body";
    };
  };
in
pkgs.testers.runNixOSTest {
  name = "msgvault";

  node.specialArgs = { inherit self; };

  nodes.server =
    { nodes, ... }:
    {
      imports = [ ../default.nix ];

      networking.firewall.allowedTCPPorts = [
        8094
        9123
      ];

      services.msgvault = {
        enable = true;
        apiKeyFile = pkgs.writeText "api-key" key;
        api = {
          listen = [
            {
              addr = "0.0.0.0";
              port = 8094;
            }
          ];
          allow = [ nodes.client.networking.primaryIPAddress ];
        };
        relay = {
          enable = true;
          origin = "https://${publicName}";
          listen = [
            {
              addr = "0.0.0.0";
              port = 9123;
            }
          ];
          allow = [ "127.0.0.1" ];
          authHeaderFile = pkgs.writeText "nginx-auth.conf" "proxy_set_header Authorization \"Bearer ${key}\";";
        };
      };
    };

  nodes.client = { };

  testScript = ''
    import json
    import shlex

    start_all()
    server.wait_for_unit("msgvault.service")
    server.wait_for_open_port(8093)
    server.wait_for_unit("nginx.service")

    def http_code(machine, *args):
        return machine.succeed(
            "curl -s -o /dev/null -w '%{http_code}' " + " ".join(shlex.quote(a) for a in args)
        ).strip()

    auth = ["-H", "Authorization: Bearer ${key}"]
    api = "http://server:8094/api/v1"

    with subtest("the daemon requires the key, even from loopback"):
        server.wait_until_succeeds(
            "curl -sf -H 'Authorization: Bearer ${key}' http://127.0.0.1:8093/api/v1/stats"
        )
        assert http_code(server, "http://127.0.0.1:8093/api/v1/stats") == "401"

    with subtest("a client with the key reaches the API through the proxy"):
        assert http_code(client, f"{api}/stats") == "401"
        assert http_code(client, *auth, f"{api}/stats") == "200"

    with subtest("the proxy serves only its allowed clients"):
        assert http_code(server, *auth, "http://127.0.0.1:8094/api/v1/stats") == "403"

    with subtest("a message imported through the proxy is searchable"):
        client.succeed(
            "curl -sf " + " ".join(shlex.quote(a) for a in [
                *auth, "-H", "Content-Type: application/json",
                "-d", ${builtins.toJSON message}, f"{api}/import/message",
            ])
        )
        found = json.loads(client.succeed(
            "curl -sf " + " ".join(shlex.quote(a) for a in auth)
            + f" -G --data-urlencode q=importmarker {api}/search"
        ))
        assert "importmarker" in json.dumps(found), found

    with subtest("a client with the key reaches MCP through the proxy"):
        initialize = json.dumps({
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                       "clientInfo": {"name": "test", "version": "0"}},
        })
        mcp = [*auth, "-H", "Content-Type: application/json",
               "-H", "Accept: application/json, text/event-stream",
               "-d", initialize, "http://server:8094/mcp"]
        client.wait_until_succeeds(
            "curl -sf " + " ".join(shlex.quote(a) for a in mcp), timeout=60
        )
        assert http_code(client, *mcp[2:]) == "401"

    with subtest("the relay adds the key and refuses other origins"):
        relay = "http://127.0.0.1:9123/api/v1/stats"
        assert http_code(server, relay) == "200"
        assert http_code(server, "-H", "Origin: https://${publicName}", relay) == "200"
        assert http_code(server, "-H", "Origin: https://evil.example", relay) == "403"

    with subtest("the relay serves only its allowed peers"):
        assert http_code(client, "http://server:9123/api/v1/stats") == "403"
  '';
}
