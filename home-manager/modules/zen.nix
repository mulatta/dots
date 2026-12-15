{
  inputs,
  pkgs,
  lib,
  ...
}:
{
  imports = [
    inputs.zen-browser.homeModules.default
  ];

  programs.zen-browser = {
    enable = true;
    policies = {
      LegacyProfiles = true;
      DisableAppUpdate = true;
      DisableTelemetry = true;
      DisableFirefoxStudies = true;
      DisablePocket = true;
      PasswordManagerEnabled = false;
      OfferToSaveLogins = false;

      Permissions.Microphone.Allow = [
        "https://neko.mulatta.io"
        "https://neko.sjanglab.org"
      ];

      ExtensionSettings = {
        "uBlock0@raymondhill.net" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
          installation_mode = "normal_installed";
        };
        "{446900e4-71c2-419f-a6a7-df9c091e268b}" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/bitwarden-password-manager/latest.xpi";
          installation_mode = "normal_installed";
        };
        "clipper@obsidian.md" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/web-clipper-obsidian/latest.xpi";
          installation_mode = "normal_installed";
        };
        "zotero@chnm.gmu.edu" = {
          install_url = "https://www.zotero.org/download/connector/dl?browser=firefox";
          installation_mode = "normal_installed";
        };
        "mediaharvest@mediaharvest.app" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/media-harvest/latest.xpi";
          installation_mode = "normal_installed";
        };
        "ff2mpv@yossarian.net" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/ff2mpv/latest.xpi";
          installation_mode = "normal_installed";
        };
      };
    };

    nativeMessagingHosts = [
      pkgs.ff2mpv-rust
    ];

    profiles.default = {
      isDefault = true;
      settings = {
        "browser.startup.homepage" = "about:blank";
        "browser.newtabpage.enabled" = false;
        "browser.shell.checkDefaultBrowser" = false;
        "browser.warnOnQuitShortcut" = false;
        "browser.tabs.loadBookmarksInTabs" = true;

        "browser.urlbar.suggest.engines" = false;

        "dom.security.https_only_mode" = true;

        "browser.contentblocking.category" = "custom";
        "network.cookie.cookieBehavior" = 4;
        "network.dns.disablePrefetch" = true;
        "network.http.speculative-parallel-limit" = 0;
        "network.prefetch-next" = false;
        "privacy.clearOnShutdown_v2.browsingHistoryAndDownloads" = false;
        "privacy.clearOnShutdown_v2.cache" = false;
        "privacy.clearOnShutdown_v2.cookiesAndStorage" = false;
        "privacy.clearOnShutdown_v2.formdata" = true;
        "privacy.history.custom" = true;

        "signon.autofillForms" = false;
        "signon.generation.enabled" = false;
        "signon.management.page.breach-alerts.enabled" = false;
        "signon.rememberSignons" = false;

        "extensions.update.enabled" = false;
        "xpinstall.signatures.required" = false;

        "browser.translations.automaticallyPopup" = false;
        "browser.translations.mostRecentTargetLanguages" = "ko";

        "zen.view.compact.enable-at-startup" = true;
        "zen.view.compact.hide-toolbar" = true;
        "zen.view.compact.should-enable-at-startup" = true;
        "zen.view.compact.toolbar-flash-popup" = true;
        "zen.view.use-single-toolbar" = false;

        "zen.workspaces.separate-essentials" = false;
        "zen.workspaces.show-workspace-indicator" = true;

        "uc.bookmarks.center-toolbar" = true;
        "uc.bookmarks.expand-on-hover" = true;
        "uc.bookmarks.expand-on-search" = true;
        "uc.bookmarks.hide-favicons" = true;
        "uc.bookmarks.hide-folder-icons" = true;
        "uc.bookmarks.hide-name" = true;
        "uc.bookmarks.position-toolbar" = "right";
        "uc.bookmarks.transparent" = true;
      };

      search = {
        force = true;
        default = "google";
        engines = {
          "NixOS Options" = {
            urls = [ { template = "https://search.nixos.org/options?channel=unstable&query={searchTerms}"; } ];
            definedAliases = [ "@no" ];
          };
          "Home-manager Options" = {
            urls = [ { template = "https://home-manager-options.extranix.com/?query={searchTerms}"; } ];
            definedAliases = [ "@hm" ];
          };
          "Nix Packages" = {
            urls = [ { template = "https://search.nixos.org/packages?type=packages&query={searchTerms}"; } ];
            definedAliases = [ "@np" ];
          };
          "GitHub Search" = {
            urls = [ { template = "https://github.com/search?q={searchTerms}&type=code"; } ];
            definedAliases = [ "@gs" ];
          };
          "Danawa" = {
            urls = [ { template = "https://search.danawa.com/dsearch.php?query={searchTerms}"; } ];
            definedAliases = [ "@da" ];
          };
        };
      };
    };
  };

  # macOS GUI launches don't inherit shell env, and without MOZ_LEGACY_PROFILES each store path gets a new Zen profile.
  launchd.agents.zen-legacy-profiles = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "/bin/launchctl"
        "setenv"
        "MOZ_LEGACY_PROFILES"
        "1"
      ];
      RunAtLoad = true;
    };
  };

  # The zen-browser wrapper does not register native messaging hosts on macOS.
  home.file."Library/Application Support/Mozilla/NativeMessagingHosts/ff2mpv.json" =
    pkgs.lib.mkIf pkgs.stdenv.hostPlatform.isDarwin
      {
        source = "${pkgs.ff2mpv-rust}/lib/mozilla/native-messaging-hosts/ff2mpv.json";
      };

  # macOS GUI apps don't inherit shell PATH.
  xdg.configFile."ff2mpv-rust.json" = pkgs.lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    text = builtins.toJSON {
      player_command = "${pkgs.mpv}/bin/mpv";
      player_args = [
        "--no-terminal"
        "--script-opts=ytdl_hook-ytdl_path=${pkgs.yt-dlp}/bin/yt-dlp"
        "--"
      ];
    };
  };
}
