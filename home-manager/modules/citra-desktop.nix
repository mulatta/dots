{
  config,
  lib,
  pkgs,
  ...
}:
let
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

  # Args go through stdin so the RDP password stays out of argv.
  launcher = pkgs.writeShellApplication {
    name = "citra-desktop";
    # Finder launches the app with a bare PATH.
    runtimeInputs = [
      freerdp
      pkgs.netcat
      config.programs.rbw.package
    ];
    text = ''
      host=10.208.0.10
      # Naru is direct at home; fall back to WireGuard when its path is down.
      nc -z -w 2 "$host" 3389 2>/dev/null || host="[fd28:387a:8e:7600:f53d:6c67:5495:67eb]"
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
