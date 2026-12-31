{
  self,
  config,
  lib,
  pkgs,
  ...
}:
let
  vars = config.clan.core.vars.generators;
  clients.hermes = {
    send = "listed";
    tokenHash = vars.puppetroid-client-hermes.files.hash.value;
  };
  clientToken = {
    files.token.secret = true;
    files.hash.secret = false;
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssl
    ];
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/token"
      printf 'sha256:%s' "$(sha256sum < "$out/token" | cut -d ' ' -f 1)" > "$out/hash"
    '';
  };
in
{
  imports = [
    self.inputs.puppetroid.nixosModules.default
    self.inputs.puppetroid.nixosModules.sms
    self.inputs.puppetroid.nixosModules.calls
    self.inputs.puppetroid.nixosModules.kakaotalk
  ];

  clan.core.vars.generators.puppetroid-phone = {
    prompts.serial = {
      description = "Serial of the phone puppetroid owns, as adb devices prints it";
      type = "line";
      persist = true;
    };
    files.serial.restartUnits = [ "puppetroid.service" ];
  };

  clan.core.vars.generators.puppetroid-companion = {
    files.keystore.restartUnits = [ "puppetroid.service" ];
    files.password.restartUnits = [ "puppetroid.service" ];
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jdk_headless
      pkgs.openssl
    ];
    script = ''
      openssl rand -base64 32 | tr -d '\n' > "$out/password"
      keytool -genkeypair -noprompt \
        -storetype PKCS12 -keystore "$out/keystore" -storepass:file "$out/password" \
        -alias companion -keyalg RSA -keysize 4096 -validity 36500 \
        -dname CN=puppetroid-companion
    '';
  };

  clan.core.vars.generators.puppetroid-client-hermes = clientToken // {
    share = true;
  };
  clan.core.vars.generators.puppetroid-client-hermes-screen = clientToken // {
    share = true;
  };
  clan.core.vars.generators.puppetroid-client-voice = clientToken // {
    share = true;
  };
  clan.core.vars.generators.puppetroid-client-calls-test = clientToken;

  clan.core.vars.generators.puppetroid-audit = {
    files.hash-key.restartUnits = [ "puppetroid.service" ];
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssl
    ];
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/hash-key"
    '';
  };

  clan.core.vars.generators.phone-ap = {
    files.ssid.restartUnits = [
      "hostapd.service"
      "puppetroid.service"
    ];
    files.passphrase.restartUnits = [
      "hostapd.service"
      "puppetroid.service"
    ];
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssl
    ];
    script = ''
      printf 'ap-%s' "$(openssl rand -hex 4)" > "$out/ssid"
      openssl rand -hex 24 | tr -d '\n' > "$out/passphrase"
    '';
  };

  mulatta.reach.puppetroid-kakaotalk = {
    port = 7441;
    from = [ "citra" ];
  };

  mulatta.reach.puppetroid-sms = {
    port = 7442;
    from = [ "citra" ];
  };

  mulatta.reach.puppetroid-calls = {
    port = 7443;
    from = [ "citra" ];
  };

  mulatta.reach.puppetroid-screen = {
    port = 7444;
    from = [ "citra" ];
  };

  # nixpkgs turns management frame protection on, which brcmfmac is not known to do as an access point.
  services.hostapd.radios.wld0.networks.wld0.settings.ieee80211w = lib.mkForce 0;

  puppetroid = {
    enable = true;
    operators = [ "seungwon" ];
    audit.hashKeyFile = vars.puppetroid-audit.files.hash-key.path;
    companion = {
      keystoreFile = vars.puppetroid-companion.files.keystore.path;
      keystorePasswordFile = vars.puppetroid-companion.files.password.path;
    };
    accessPoint = {
      enable = true;
      device = "phone";
      interface = "wld0";
      uplink = "end0";
      address = "10.91.7.1/24";
      countryCode = "KR";
      channel = 36;
      ssidFile = vars.phone-ap.files.ssid.path;
      passphraseFile = vars.phone-ap.files.passphrase.path;
      logQueries = true;
    };
    devices.phone = {
      serialFile = vars.puppetroid-phone.files.serial.path;
      unlistedApps = "remove";
      # Google Play installs these as parts of the system and would put them back.
      apps."com.google.android.contactkeys" = { };
      apps."com.google.android.safetycore" = { };
      apps."com.google.android.verifier" = { };
      # Emergency alerts sound through do not disturb, and their switches are in no settings table.
      apps."com.google.android.cellbroadcastreceiver".state = "disabled";
      # Installed by hand from Google Play, to try screen scripts on.
      keepApps = [
        "com.coupang.mobile"
        "com.nhn.android.nmap"
      ];
      settings = {
        global.stay_on_while_plugged_in = "3";
        global.protect_battery = "1";
        global.adb_wifi_enabled = "0";
        global.adb_allowed_connection_time = "0";
        system.screen_off_timeout = "15000";
        system.SOFTWARE_UPDATE_WIFI_ONLY2 = "0";
        system.rcs_user_setting = "0";
        # The keyguard stays away while the phone is plugged in; lockOnUnplug locks it when USB power is lost.
        secure.lock_screen_lock_after_timeout = "2147483647";
        secure.block_usb_lock = "0";
      };
      apps."at.bitfire.davdroid" = {
        state = "installed";
        apk = pkgs.fetchurl {
          url = "https://f-droid.org/repo/at.bitfire.davdroid_405220004.apk";
          hash = "sha256-nXlEe64KbhhP9JwUbkJ+lX+K0xELsTd0pUF62jrzo9E=";
        };
        permissions = {
          "android.permission.READ_CONTACTS" = "grant";
          "android.permission.WRITE_CONTACTS" = "grant";
          "android.permission.READ_CALENDAR" = "grant";
          "android.permission.WRITE_CALENDAR" = "grant";
          "android.permission.POST_NOTIFICATIONS" = "grant";
        };
      };
      apps."com.kakao.talk".permissions = {
        "android.permission.READ_CONTACTS" = "grant";
        "android.permission.READ_MEDIA_IMAGES" = "grant";
      };
      panel = "off";
      dnd = "none";
      lockOnUnplug = true;
      serverIdle = 10;
      calls = true;
      audioLink.enable = true;
      dial.enable = true;
    };
    adapters.kakaotalk = {
      device = "phone";
      chat = {
        enable = true;
        listen = "${config.networking.naru.ipv4}:${toString config.mulatta.reach.puppetroid-kakaotalk.port}";
        inherit clients;
        sendFiles = true;
      };
    };
    adapters.calls = {
      device = "phone";
      calls = {
        enable = true;
        listen = "${config.networking.naru.ipv4}:${toString config.mulatta.reach.puppetroid-calls.port}";
        country = "+82";
        # Above the 300 seconds at which Hermes' call plugin ends a call, so the goodbye is still heard.
        longestCall = 330;
        clients.test.tokenHash = vars.puppetroid-client-calls-test.files.hash.value;
        clients.voice = {
          tokenHash = vars.puppetroid-client-voice.files.hash.value;
          dial = "listed";
        };
      };
    };
    adapters.screen = {
      device = "phone";
      screenMcp = {
        enable = true;
        listen = "${config.networking.naru.ipv4}:${toString config.mulatta.reach.puppetroid-screen.port}";
        apps = "all";
        capture = "all";
        clients.hermes.tokenHash = vars.puppetroid-client-hermes-screen.files.hash.value;
      };
    };
    adapters.sms = {
      device = "phone";
      sms.country = "+82";
      chat = {
        enable = true;
        listen = "${config.networking.naru.ipv4}:${toString config.mulatta.reach.puppetroid-sms.port}";
        inherit clients;
      };
    };
  };
}
