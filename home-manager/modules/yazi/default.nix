{
  pkgs,
  lib,
  self,
  ...
}:
let
  selfPkgs = self.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  home.packages =
    with pkgs;
    [
      yazi
      selfPkgs.yazi-preview-tools
    ]
    ++ lib.optionals (!pkgs.stdenv.hostPlatform.isDarwin) [ pkgs.fontpreview ];

  xdg.configFile."yazi/plugins".source = "${selfPkgs.yazi-plugins}/share/yazi/plugins";
}
