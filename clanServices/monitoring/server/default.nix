{ agents, viewers }:
{
  imports = [
    (import ./front.nix { inherit agents viewers; })
    (import ./metrics.nix { inherit agents; })
    ./alerts.nix
    ./logs.nix
  ];
}
