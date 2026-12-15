{ config, lib, ... }:
{
  imports = [ ./radicle-node.nix ];

  mulatta.reach.radicle = lib.mkIf config.services.radicle.enable {
    port = config.services.radicle.node.listenPort;
    from = "mesh";
  };

  services.radicle = {
    node.openFirewall = false;

    followDids = lib.attrValues {
      taps = "did:key:z6MkkV8YjYkBowG8oFyMqwe1Lnp3B9TmJtTSjNNFY6mcxGJY";
      dots-actions = "did:key:z6MkrAWJwxJwP8DPKL7aaMQpDq9FurZ6WfrnaRz3uVAUnPg9";
      mulatta = "did:key:z6MkkGbVHDVLst7JZgrH8iTCK6YGg4GJKAuEoPEcrokykNkk";
    };

    seedRepositories = lib.attrValues {
      dots = "rad:z4SMvWSqp66q9fMnmvbZ2uhWmn28y";
      blog = "rad:z3FM8sqh54MUW273vfZCExrgxYHpn";
      homepage = "rad:z3EM9Hr4NCQ6oi8NanciTbURWv89S";
      cv = "rad:zsn1Vdw1bmymHfWkZXyb5yiCEYyL";
    };

    connectNodes = [
      "z6MkkV8YjYkBowG8oFyMqwe1Lnp3B9TmJtTSjNNFY6mcxGJY@rad.mulatta.io:8776"
      "z6MkqRXPuCo1ykP1korSc2sMKjTQxyHcvuSG3D2CQ17ZmFgd@malt.n:8776"
      "z6MkiZyr4pSkPx9pdjF7qH2ns3Sq2PhptbMmJzKTAoEfcfnd@pint.n:8776"
    ];
  };
}
