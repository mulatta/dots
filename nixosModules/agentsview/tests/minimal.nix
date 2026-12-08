{
  pkgs,
  self,
}:

pkgs.testers.runNixOSTest {
  name = "agentsview-minimal";

  node.specialArgs = { inherit self; };

  nodes.machine = {
    imports = [ ../default.nix ];
    services.agentsview.enable = true;
  };

  testScript = ''
    machine.wait_for_unit("agentsview.service")
    machine.wait_for_open_port(8080)

    with subtest("a loopback archive without a token answers locally"):
        machine.succeed("curl -sf http://127.0.0.1:8080/api/v1/sessions")

    with subtest("nothing for pushing hosts, MCP, or the relay exists"):
        machine.fail("id agentsview-inbox")
        machine.fail("test -e /var/lib/agentsview-inbox")
        for unit in ["agentsview-worktree-mappings", "agentsview-mcp", "nginx"]:
            machine.fail(f"systemctl cat {unit}.service")
  '';
}
