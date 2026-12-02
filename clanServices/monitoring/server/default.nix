{ agents, viewers }:
{
  imports = [
    (import ./metrics.nix { inherit agents viewers; })
    (import ./logs.nix { inherit agents viewers; })
    (import ./alerts.nix { inherit viewers; })
  ];
}
