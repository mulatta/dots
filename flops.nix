{
  machines.rhesus = {
    class = "darwin";
    system = "aarch64-darwin";
    targetHost = "root@rhesus.x";
    external = true;
  };

  machines.malt = {
    class = "nixos";
    system = "x86_64-linux";
    targetHost = "root@malt.x";
    external = true;
  };

  machines.citra = {
    class = "nixos";
    system = "x86_64-linux";
    targetHost = "root@citra.x";
    external = true;
  };

  machines.taps = {
    class = "nixos";
    system = "x86_64-linux";
    targetHost = "root@taps.x";
    external = true;
  };

  machines.cask = {
    class = "nixos";
    system = "x86_64-linux";
    targetHost = "root@cask.x";
    external = true;
  };

  machines.pint = {
    class = "nixos";
    system = "aarch64-linux";
    targetHost = "root@pint.x";
    external = true;
  };
}
