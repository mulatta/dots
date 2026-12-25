{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.asterisk;
  audiosocket = "127.0.0.1:9092";
  sipPort = 5060;
  # A call takes two ports. The rest covers calls that have not yet timed out.
  rtpPorts = {
    from = 10000;
    to = 10007;
  };
  phones = {
    mac = "201";
    iphone = "202";
  };
  generator = name: "asterisk-${name}";
  modules = [
    "res_pjproject"
    "res_sorcery_config"
    "res_sorcery_memory"
    "res_sorcery_astdb"
    "res_timing_timerfd"
    "res_pjsip"
    "res_pjsip_session"
    "res_pjsip_pubsub"
    "res_pjsip_sdp_rtp"
    "res_pjsip_authenticator_digest"
    "res_pjsip_endpoint_identifier_user"
    "res_pjsip_registrar"
    "res_pjsip_nat"
    "res_rtp_asterisk"
    "res_audiosocket"
    "chan_audiosocket"
    "chan_pjsip"
    "codec_opus_open_source"
    "codec_g722"
    "codec_alaw"
    "codec_resample"
    "bridge_simple"
    "pbx_config"
    "app_dial"
    "func_uuid"
  ];
  # Asterisk logs an error for each of these that is missing.
  quiet = map (name: "${name}.conf") [
    "acl"
    "ccss"
    "cel"
    "features"
    "pjproject"
    "stasis"
    "udptl"
  ];
in
{
  clan.core.vars.generators = lib.mapAttrs' (
    name: _:
    lib.nameValuePair (generator name) {
      files.password.deploy = false;
      files.auth.restartUnits = [ "asterisk.service" ];
      runtimeInputs = [ pkgs.openssl ];
      script = ''
        openssl rand -hex 12 | tr -d '\n' > "$out/password"
        printf 'password=%s\n' "$(cat "$out/password")" > "$out/auth"
      '';
    }
  ) phones;

  services.asterisk = {
    enable = true;
    useTheseDefaultConfFiles = [ ];
    confFiles = lib.genAttrs quiet (_: "") // {
      "asterisk.conf" = ''
        [directories]
        astetcdir => /etc/asterisk
        astmoddir => ${cfg.package}/lib/asterisk/modules
        astdatadir => ${cfg.package}/var/lib/asterisk
        astvarlibdir => /var/lib/asterisk
        astdbdir => /var/lib/asterisk
        astkeydir => /var/lib/asterisk
        astagidir => /var/lib/asterisk
        astspooldir => /var/lib/asterisk
        astlogdir => /var/lib/asterisk
        astrundir => /run/asterisk
      '';
      "modules.conf" = ''
        [modules]
        autoload=no
        ${lib.concatMapStringsSep "\n" (module: "require=${module}.so") modules}
      '';
      "logger.conf" = ''
        [general]
        [logfiles]
        console => warning,error
      '';
      "cdr.conf" = ''
        [general]
        enable=no
      '';
      # Asterisk's sample has no Korea. The tones are those of the annex to ITU Operational Bulletin 781.
      "indications.conf" = ''
        [general]
        country=kr

        [kr]
        description=Korea (Republic of)
        ringcadence=1000,2000
        dial=350+440
        ring=440+480/1000,0/2000
        busy=480+620/500,0/500
        congestion=480+620/300,0/200
        callwaiting=350+440/250,0/250,350+440/250,0/3250
      '';
      "rtp.conf" = ''
        [general]
        rtpstart=${toString rtpPorts.from}
        rtpend=${toString rtpPorts.to}
      '';
      "pjsip.conf" = ''
        [tcp]
        type=transport
        protocol=tcp
        bind=0.0.0.0:${toString sipPort}
      ''
      + lib.concatStrings (
        lib.mapAttrsToList (name: extension: ''

          [${extension}]
          type=auth
          auth_type=userpass
          username=${extension}
          #include "/run/credentials/asterisk.service/${name}"

          [${extension}]
          type=aor
          max_contacts=1
          remove_existing=yes

          [${extension}]
          type=endpoint
          context=phones
          auth=${extension}
          aors=${extension}
          disallow=all
          allow=opus,g722,alaw
          rewrite_contact=yes
          rtp_symmetric=yes
          rtp_timeout=60
          rtp_timeout_hold=600
        '') phones
      );
      # The AudioSocket application carries only 8 kHz, so the call goes through its channel driver.
      "extensions.conf" = ''
        [phones]
        exten => 100,1,Dial(AudioSocket/${audiosocket}/''${UUID()}/c(slin16))
      '';
    };
  };

  systemd.services.asterisk = {
    # The module leaves a changed configuration unread until someone restarts the unit.
    restartIfChanged = lib.mkForce true;
    restartTriggers = lib.attrValues (
      lib.mapAttrs (name: _: config.environment.etc."asterisk/${name}".source) cfg.confFiles
    );
    # The module copies the package's /var skeleton as root, once, so an update would leave old files there.
    preStart = lib.mkForce "";
    serviceConfig = {
      # nixpkgs builds Asterisk without systemd, so it reports no readiness.
      Type = lib.mkForce "exec";
      PIDFile = lib.mkForce null;
      ExecStart = lib.mkForce "${cfg.package}/bin/asterisk -C /etc/asterisk/asterisk.conf -f";
      Restart = "on-failure";
      User = "asterisk";
      Group = "asterisk";
      LoadCredential = lib.mapAttrsToList (
        name: _: "${name}:${config.clan.core.vars.generators.${generator name}.files.auth.path}"
      ) phones;
      StateDirectory = "asterisk";
      StateDirectoryMode = "0700";
      RuntimeDirectory = "asterisk";
      RuntimeDirectoryMode = "0700";
      CapabilityBoundingSet = "";
      NoNewPrivileges = true;
      PrivateDevices = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_NETLINK"
        "AF_UNIX"
      ];
    };
  };

  networking.firewall.interfaces.tailscale0 = {
    allowedTCPPorts = [ sipPort ];
    allowedUDPPortRanges = [ rtpPorts ];
  };
}
