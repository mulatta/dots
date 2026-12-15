let
  baseDomain = "mulatta.io";
in
{
  services.kanidm.provision = {
    groups = {
      people.members = [
        "seungwon"
        "friends"
      ];
      friends.members = [
        "mingyu"
        "hyotaek"
        "jinseok"
      ];
    };

    persons = {
      seungwon = {
        displayName = "Seungwon";
        mailAddresses = [
          "seungwon@${baseDomain}"
          "acme@${baseDomain}"
          "billings@${baseDomain}"
          "postmaster@${baseDomain}"
          "security@${baseDomain}"
        ];
      };
      mingyu = {
        displayName = "Mingyu";
        mailAddresses = [ "mid169@naver.com" ];
      };
      hyotaek = {
        displayName = "Hyotaek";
        mailAddresses = [ "kht1790@naver.com" ];
      };
      jinseok = {
        displayName = "Jinseok";
        mailAddresses = [ "wlstjr0033@naver.com" ];
      };
    };
  };
}
