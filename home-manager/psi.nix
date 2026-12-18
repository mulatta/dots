{ ... }:
{
  imports = [
    ./modules/docker.nix
    ./modules/gpu-support.nix
    ./modules/ai.nix
    ./modules/tailscale-userspace.nix
  ];

  services.agentsview-push = {
    enable = true;
    target = "citra.n";
  };
}
