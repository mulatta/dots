{ config, pkgs, ... }:
{
  clan.core.vars.generators.home-wifi = {
    files."wpa_supplicant.conf" = {
      secret = true;
      owner = "wpa_supplicant";
      restartUnits = [ "wpa_supplicant-wld0.service" ];
    };
    prompts.ssid = {
      description = "Home Wi-Fi SSID";
      type = "hidden";
    };
    prompts.password = {
      description = "Home Wi-Fi password";
      type = "hidden";
    };
    script = ''
      ssid=$(cat "$prompts/ssid")
      password=$(cat "$prompts/password")
      printf 'network={\n\tssid="%s"\n\tpsk="%s"\n}\n' "$ssid" "$password" > "$out/wpa_supplicant.conf"
    '';
  };

  hardware.facter.detected.dhcp.interfaces = [
    "end0"
    "wld0"
  ];

  systemd.network.networks."40-wld0" = {
    dhcpV4Config.RouteMetric = 2048;
    ipv6AcceptRAConfig.RouteMetric = 2048;
  };

  networking = {
    useDHCP = false;
    wireless = {
      enable = true;
      interfaces = [ "wld0" ];
      userControlled = true;
      extraConfig = "country=KR";
      extraConfigFiles = [
        config.clan.core.vars.generators.home-wifi.files."wpa_supplicant.conf".path
      ];
    };
  };

  environment.systemPackages = [ pkgs.iw ];
}
