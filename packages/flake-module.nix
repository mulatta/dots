{
  perSystem =
    {
      pkgs,
      lib,
      inputs',
      self',
      ...
    }:
    let
      withoutUpstreamTests =
        pkg:
        pkg.overrideAttrs (old: {
          passthru = old.passthru // {
            tests = { };
          };
        });
    in
    {
      packages = {
        archify-cli = pkgs.callPackage ./archify-cli { };
        email-sync = pkgs.callPackage ./email-sync { rbw = self'.packages.rbw-session; };
        gitea = withoutUpstreamTests (pkgs.callPackage ./gitea { });
        hindsight = pkgs.callPackage ./hindsight { inherit (inputs'.llm-agents.packages) hindsight; };
        instagram-cli = pkgs.callPackage ./instagram-cli { };
        jellyfin-plugin-sso-auth = pkgs.callPackage ./jellyfin-plugin-sso-auth { };
        ifmt = pkgs.callPackage ./ifmt { };
        iets = pkgs.callPackage ./iets { iets = inputs'.iets.packages.default; };
        loc = pkgs.callPackage ./loc { };
        maiao = pkgs.callPackage ./maiao { };
        merge-when-green = pkgs.callPackage ./merge-when-green {
          inherit (self'.packages) ifmt iets;
        };
        miniflux = withoutUpstreamTests (pkgs.callPackage ./miniflux { });
        miniflux-sync = pkgs.callPackage ./miniflux-sync { };
        msgvault = pkgs.callPackage ./msgvault { };
        msmtp-with-sent = pkgs.callPackage ./msmtp-with-sent { };
        nextflow-language-server = pkgs.callPackage ./nextflow-language-server { };
        # Paperless's interpreter, so the entry point loads there.
        paperless-rhwp = pkgs.paperless-ngx.python.pkgs.callPackage ./paperless-rhwp {
          rhwp = inputs'.rhwp.packages.rhwp-cli;
        };
        radicle-httpd = withoutUpstreamTests (pkgs.callPackage ./radicle-httpd { });
        rbw-session = pkgs.callPackage ./rbw-session { };
        rhwp = inputs'.rhwp.packages.rhwp-cli;
        rsshub = pkgs.callPackage ./rsshub {
          rsshub = pkgs.rsshub;
        };
        trek = pkgs.callPackage ./trek { };
        tree-sitter-nextflow = pkgs.callPackage ./tree-sitter-nextflow { };
        updater = pkgs.callPackage ./updater { };
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        dbus-broker = pkgs.callPackage ./dbus-broker { };
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
        openlogi = pkgs.callPackage ./openlogi { };
        radicle-desktop = pkgs.callPackage ./radicle-desktop { };
        systemctl-macos = pkgs.callPackage ./systemctl { };
      };
    };
}
