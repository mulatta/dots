{ pkgs, ... }:
let
  # RFC 9116 treats a security.txt past this date as stale.
  expires = "2027-04-22T00:00:00Z";

  # An empty Web Key Directory, so gpg's WKD lookups get a 404 here.
  openpgpkeyDir = pkgs.runCommand "openpgpkey" { } ''
    mkdir -p $out/hu
    touch $out/policy
  '';
  securityTxtFile = pkgs.writeText "security.txt" ''
    Contact: mailto:security@mulatta.io
    Expires: ${expires}
    Preferred-Languages: en, ko
    Canonical: https://mulatta.io/.well-known/security.txt
  '';
in
{
  services.nginx.virtualHosts = {
    "home.mulatta.io".locations = {
      "= /.well-known/security.txt".return = "308 https://mulatta.io/.well-known/security.txt";
      "~ ^/\\.well-known/".extraConfig = "return 404;";
    };
    "mulatta.io".locations = {
      "= /.well-known/security.txt" = {
        alias = securityTxtFile;
        extraConfig = ''
          default_type "text/plain; charset=utf-8";
        '';
      };
      "^~ /.well-known/openpgpkey/" = {
        alias = "${openpgpkeyDir}/";
        extraConfig = ''
          default_type "application/octet-stream";
        '';
      };
    };
  };
}
