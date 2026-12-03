{ pkgs, ... }:
let
  # RFC 9116 treats a security.txt past this date as stale.
  expires = "2027-04-22T00:00:00Z";
  securityTxt = pkgs.writeText "security.txt" ''
    Contact: mailto:security@mulatta.io
    Expires: ${expires}
    Preferred-Languages: en, ko
    Canonical: https://mulatta.io/.well-known/security.txt
  '';

  # An empty Web Key Directory, so gpg's WKD lookups get a 404 here.
  openpgpkeyDir = pkgs.runCommand "openpgpkey" { } ''
    mkdir -p $out/hu
    touch $out/policy
  '';
in
{
  services.telegraf.extraConfig.inputs.file = [
    {
      data_format = "prometheus";
      files = [
        (pkgs.runCommand "security-txt.prom" { } ''
          echo "security_txt_expires $(date -ud ${expires} +%s)" > $out
        '')
      ];
    }
  ];

  services.nginx.virtualHosts = {
    "blog.mulatta.io" = {
      useACMEHost = "mulatta.io";
      forceSSL = true;
      mulatta.indexed = true;
      root = "/var/lib/gitea-publications/blog/current";
      mulatta.securityHeaders = "deny";
      extraConfig = ''
        if ($block_dotted) { return 404; }
      '';
      locations."/".tryFiles = "$uri $uri/ =404";
    };
    "mulatta.io" = {
      useACMEHost = "mulatta.io";
      forceSSL = true;
      mulatta.indexed = true;
      root = "/var/lib/gitea-publications/homepage/current";
      mulatta.securityHeaders = "deny";
      extraConfig = ''
        if ($block_dotted) { return 404; }
      '';
      locations = {
        "= /cv.pdf" = {
          alias = "/var/lib/gitea-publications/cv/current/cv.pdf";
          extraConfig = ''
            default_type application/pdf;
            expires 300s;
          '';
        };
        "= /.well-known/security.txt" = {
          alias = securityTxt;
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
        "/".tryFiles = "$uri $uri/ =404";
      };
    };
    "www.mulatta.io" = {
      useACMEHost = "mulatta.io";
      forceSSL = true;
      globalRedirect = "mulatta.io";
    };
  };
}
