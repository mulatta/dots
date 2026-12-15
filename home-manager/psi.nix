{ ... }:
{
  imports = [
    ./modules/docker.nix
    ./modules/gpu-support.nix
    ./modules/ai.nix
  ];

  services.agentsview-push = {
    enable = true;
    target = "citra.n";
  };
}
