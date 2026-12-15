{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  citra = self.nixosConfigurations.citra.config.networking;
  naruAddress = citra.naru.ipv4;
  wireguardAddress = lib.head (
    lib.splitString "/" (lib.findFirst (lib.hasInfix ":") null citra.wireguard.interfaces.wireguard.ips)
  );

  # Grab disables macOS hotkeys and the menu drops Cmd+Q/H/W/M, so they reach GNOME.
  sdl3 = pkgs.sdl3.overrideAttrs (old: {
    env.NIX_CFLAGS_COMPILE = "-DSDL_MAC_NO_SANDBOX";
    doCheck = false;
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/video/cocoa/SDL_cocoaevents.m \
        --replace-fail 'keyEquivalent:@"q"' 'keyEquivalent:@""' \
        --replace-fail 'keyEquivalent:@"h"' 'keyEquivalent:@""' \
        --replace-fail 'keyEquivalent:@"w"' 'keyEquivalent:@""' \
        --replace-fail 'keyEquivalent:@"m"' 'keyEquivalent:@""' \
        --replace-fail 'keyEquivalent:@","' 'keyEquivalent:@""' \
        --replace-fail 'keyEquivalent:@"f"' 'keyEquivalent:@""'
    '';
  });
  freerdp = pkgs.freerdp.override {
    inherit sdl3;
    sdl3-ttf = pkgs.sdl3-ttf.override { inherit sdl3; };
    sdl3-image = pkgs.sdl3-image.override { inherit sdl3; };
  };

  # Arguments go through stdin so the RDP password stays out of argv.
  launcher = pkgs.writeShellApplication {
    name = "citra-desktop";
    runtimeInputs = [
      freerdp
      pkgs.netcat
      config.programs.rbw.package
    ];
    text = ''
      host=${naruAddress}
      nc -z -w 2 "$host" 3389 2>/dev/null || host="[${wireguardAddress}]"
      password=$(rbw get citra-rdp)
      printf '%s\n' "/v:$host" /u:seungwon "/p:$password" /cert:tofu /dynamic-resolution \
        | sdl-freerdp /args-from:stdin
    '';
  };

  app = pkgs.writeShellScriptBin "citra-desktop" ''
    exec ${launcher}/bin/citra-desktop >>"$HOME/Library/Logs/citra-desktop.log" 2>&1
  '';
in
{
  home.packages = [ launcher ];

  targets.darwin.signedApps.citra-desktop = {
    program = lib.getExe app;
    bundle = "Citra Desktop.app";
    identifier = "io.mulatta.citra-desktop";
  };
}
