{ pkgs, ... }:
let
  socket = "tailscale/tailscaled.sock";
  tailscale = pkgs.writeShellScriptBin "tailscale" ''
    exec ${pkgs.tailscale}/bin/tailscale --socket="$XDG_RUNTIME_DIR/${socket}" "$@"
  '';
in
{
  home.packages = [ tailscale ];

  systemd.user.services.tailscaled = {
    Unit.Description = "Tailscale in userspace networking mode";
    Service = {
      ExecStart = "${pkgs.tailscale}/bin/tailscaled --tun=userspace-networking --port=0 --statedir=%S/tailscale --socket=%t/${socket}";
      RuntimeDirectory = "tailscale";
      StateDirectory = "tailscale";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
