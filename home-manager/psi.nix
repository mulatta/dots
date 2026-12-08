{ ... }:
{
  imports = [
    ./modules/docker.nix
    ./modules/gpu-support.nix
    ./modules/ai.nix
  ];

  # Naru is the only network psi shares with citra.
  services.agentsview-push = {
    enable = true;
    target = "citra.n";
  };
}
