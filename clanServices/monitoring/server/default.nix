{ agents, viewers }:
{
  imports = [
    (import ./metrics.nix { inherit agents; })
    (import ./logs.nix { inherit agents viewers; })
  ];
}
