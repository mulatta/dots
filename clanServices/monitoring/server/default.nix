{ agents, viewers }:
{
  imports = [
    (import ./front.nix { inherit agents viewers; })
    (import ./metrics.nix { inherit agents; })
    (import ./alerts.nix { inherit agents; })
    ./logs.nix
  ];
}
