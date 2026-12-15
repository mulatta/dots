# Ghostty opens file:// links with xdg-open or `open -t`, so a default handler catches both.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  opener = "${config.home.homeDirectory}/bin/tmux-open-file";

  textMimes = [
    "text/plain"
    "text/markdown"
    "text/x-log"
    "text/x-patch"
    "text/x-diff"
    "text/x-python"
    "text/x-shellscript"
    "text/x-nix"
    "text/x-csrc"
    "text/x-chdr"
    "text/x-c++src"
    "text/x-c++hdr"
    "text/rust"
    "text/x-lua"
    "application/x-shellscript"
    "application/json"
    "application/x-yaml"
    "application/toml"
    "application/octet-stream"
    "inode/x-empty"
  ];

  utis = [
    "public.plain-text"
    "public.text"
    "public.source-code"
    "public.data"
    "public.shell-script"
    "public.python-script"
    "public.json"
    "net.daringfireball.markdown"
  ];
in
lib.mkMerge [
  (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    xdg.desktopEntries.tmux-hx = {
      name = "hx (in tmux)";
      # xdg-open passes the original file:// URI to %u, keeping :line:col suffixes that %f strips.
      exec = "${opener} %u";
      terminal = false;
      mimeType = textMimes;
      noDisplay = true;
    };

    xdg.mimeApps = {
      enable = true;
      defaultApplications = lib.genAttrs textMimes (_: "tmux-hx.desktop");
    };
  })

  (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    # LaunchServices opens only bundles, and indexes only paths outside /nix/store.
    home.activation.tmuxHxApp = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      app="$HOME/Applications/tmux-hx.app"
      legacy="$HOME/Applications/tmux-nvim.app"
      if [ -d "$legacy" ]; then
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
          -u "$legacy" || true
        rm -rf "$legacy"
      fi
      /usr/bin/osacompile -o "$app" -e '
        on open theFiles
          repeat with f in theFiles
            do shell script "${opener} " & quoted form of POSIX path of f
          end repeat
        end open
        on run
        end run
      '
      # osacompile assigns a random CFBundleIdentifier, and duti targets it.
      /usr/bin/plutil -replace CFBundleIdentifier -string io.mulatta.tmux-hx \
        "$app/Contents/Info.plist"
      /usr/bin/plutil -replace CFBundleDocumentTypes -json '${
        builtins.toJSON [
          {
            CFBundleTypeName = "tmux-hx documents";
            CFBundleTypeRole = "Editor";
            LSHandlerRank = "Alternate";
            LSItemContentTypes = utis;
          }
        ]
      }' "$app/Contents/Info.plist"
      /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -f -R "$app"
    '';

    home.activation.tmuxHxDuti = lib.hm.dag.entryAfter [ "tmuxHxApp" ] ''
      set_tmux_hx_handler() {
        uti="$1"
        current="$(${pkgs.duti}/bin/duti -d "$uti" 2>/dev/null || true)"
        if [ "$current" = io.mulatta.tmux-hx ]; then
          return
        fi

        # duti may report error -50 for public.data even when the association took.
        ${pkgs.duti}/bin/duti -s io.mulatta.tmux-hx "$uti" all 2>/dev/null || true
        current="$(${pkgs.duti}/bin/duti -d "$uti" 2>/dev/null || true)"
        if [ "$current" != io.mulatta.tmux-hx ]; then
          ${pkgs.duti}/bin/duti -s io.mulatta.tmux-hx "$uti" all
        fi
      }

      ${lib.concatMapStringsSep "\n" (uti: ''
        set_tmux_hx_handler ${lib.escapeShellArg uti}
      '') utis}
    '';
  })
]
