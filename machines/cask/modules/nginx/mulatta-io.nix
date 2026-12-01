{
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
