{ config, pkgs, ... }:
{
  hardware.deviceTree.overlays = [
    {
      name = "bluetooth-sco-over-hci";
      dtsText = ''
        /dts-v1/;
        /plugin/;

        / {
          compatible = "brcm,bcm2712", "brcm,bcm2712-d0";
        };

        &bluetooth {
          /* A first byte of 01 routes SCO to HCI; the rest are the PCM values Raspberry Pi OS's bthelper sends. */
          brcm,bt-pcm-int-params = [01 02 00 01 01];
        };
      '';
    }
  ];

  system.checks = [
    (pkgs.runCommand "bluetooth-sco-routing-check" { nativeBuildInputs = [ pkgs.dtc ]; } ''
      for dtb in ${config.hardware.deviceTree.package}/broadcom/*.dtb; do
        echo "$dtb"
        test "$(fdtget -t bx "$dtb" bluetooth brcm,bt-pcm-int-params)" = "1 2 0 1 1"
      done
      touch "$out"
    '')
  ];
}
