{
  config,
  lib,
  pkgs,
  ...
}:
let
  gen = config.clan.core.vars.generators;
  naru = config.networking.naru;

  webRelayPort = 9122;
  mcpRelayPort = 8085;

  wireguardIPv6 =
    addresses: map (a: lib.head (lib.splitString "/" a)) (lib.filter (lib.hasInfix ":") addresses);
  ownWireguard = lib.head (wireguardIPv6 config.networking.wireguard.interfaces.wireguard.ips);

  admitted =
    name:
    lib.concatMap (admit: admit.addresses) (
      lib.filter (admit: admit.port == config.mulatta.reach.${name}.port) config.mulatta.admits
    );

  listenOn = port: address: {
    addr = if lib.hasInfix ":" address then "[${address}]" else address;
    inherit port;
  };

  token = {
    files.auth-token.secret = true;
    runtimeInputs = [ pkgs.openssl ];
  };
in
{
  services.agentsview = {
    enable = true;
    authTokenFile = gen.agentsview.files.auth-token.path;
    mcp = {
      enable = true;
      port = mcpRelayPort;
      authTokenFile = gen.agentsview-mcp.files.auth-token.path;
      listen = map (listenOn mcpRelayPort) [
        ownWireguard
        naru.ipv4
        naru.ipv6
      ];
      allow = admitted "agentsview-mcp";
    };
    settings = {
      public_url = "https://agentsview.mulatta.io";
      friction.enabled = true;
    };
    hosts = {
      rhesus = {
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBcu5xIuAk/EY0DxnpU2qENBTxG6gKRM+6EOdsejVk5P agentsview-push";
        worktrees = "/Users/seungwon/.worktrees";
      };
      citra = {
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK9ZUsyrU9F2dAcNf6H5tIXYNO9/pVGWvg186z04hWfp agentsview-push";
        worktrees = "/home/seungwon/.worktrees";
      };
      malt = {
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOgb306c0O6j7JPlE2Fb1jt+nibYILDB6QJaa+xhCfW9 agentsview-push";
        worktrees = "/home/seungwon/.worktrees";
      };
      psi = {
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHzHXSxKS3XONFqUSpd+bbkNxQZOmEGIrfVfMTAE1Prj agentsview-push";
        worktrees = "/home/seungwon/.worktrees";
      };
    };
    # agentsview has no OIDC; cask fronts it with oauth2-proxy.
    relay = {
      enable = true;
      listen = map (listenOn webRelayPort) [
        naru.ipv4
        naru.ipv6
      ];
      allow = admitted "agentsview";
      authHeaderFile = gen.agentsview.files."nginx-auth.conf".path;
    };
  };

  clan.core.vars.generators.agentsview = lib.recursiveUpdate token {
    files."nginx-auth.conf" = {
      secret = true;
      owner = "nginx";
    };
    script = ''
      token=$(openssl rand -hex 32)
      printf '%s' "$token" > "$out/auth-token"
      printf 'proxy_set_header Authorization "Bearer %s";\n' "$token" > "$out/nginx-auth.conf"
    '';
  };

  # A client holding this token reaches only the read-only MCP tools.
  clan.core.vars.generators.agentsview-mcp = token // {
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/auth-token"
    '';
  };

  mulatta.reach = {
    agentsview = {
      port = webRelayPort;
      from = [ "cask" ];
    };
    # Each MCP client arrives on the network it pushes sessions on.
    agentsview-mcp = {
      port = mcpRelayPort;
      via = [ "wireguard" ];
      from = [
        "rhesus"
        "malt"
      ];
    };
    agentsview-mcp-naru = {
      port = mcpRelayPort;
      from = [ "psi" ];
    };
    # Other hosts already reach SSH; psi reaches it only to push sessions.
    agentsview-push = {
      port = lib.head config.services.openssh.ports;
      from = [ "psi" ];
    };
  };
}
