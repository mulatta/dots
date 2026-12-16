{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.hardware.raspberry-pi.boot;
  generationsDir = "nixos";

  installer = pkgs.writeShellApplication {
    name = "rpi-bootloader-installer";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.util-linux
    ];
    text = ''
      shopt -s nullglob

      toplevel="$(readlink -f "$1")"
      fw=${lib.escapeShellArg cfg.firmwarePath}
      gens="$fw/${generationsDir}"

      if ! mountpoint -q "$fw"; then
        echo "$fw is not mounted; not installing the bootloader" >&2
        exit 1
      fi

      put() {
        cp "$1" "$2.tmp"
        mv "$2.tmp" "$2"
      }

      fwSrc=${cfg.firmwarePackage}/share/raspberrypi/boot
      for f in "$fwSrc"/start*.elf "$fwSrc"/fixup*.dat "$fwSrc"/bootcode.bin; do
        [ -e "$f" ] && put "$f" "$fw/$(basename "$f")"
      done

      mkdir -p "$gens"
      rm -rf "$gens"/.*.tmp
      declare -A keep

      entry() {
        local system dir tmp kernel params
        system="$(readlink -f "$1")"
        dir="$gens/$2"
        keep[$2]=1

        if [ "$(cat "$dir/system" 2>/dev/null)" = "$system" ] && [ -e "$dir/overlays/README" ]; then
          return
        fi
        echo "installing $system as $dir"

        tmp="$gens/.$2.tmp"
        mkdir -p "$tmp/overlays"

        kernel="$(readlink -f "$system/kernel")"
        params="$(cat "$system/kernel-params")"
        cp "$kernel" "$tmp/kernel.img"
        cp "$(readlink -f "$system/initrd")" "$tmp/initrd"
        echo "$params init=$system/init" > "$tmp/cmdline.txt"
        find -L "$system/dtbs" -name '*.dtb' -exec cp -t "$tmp/" -- {} +
        for o in "$(dirname "$kernel")"/dtbs/overlays/*; do
          cp "$o" "$tmp/overlays/"
        done
        touch "$tmp/overlays/README"
        echo "$system" > "$tmp/system"

        rm -rf "$dir"
        mv "$tmp" "$dir"
      }

      mapfile -t generations < <(
        for link in /nix/var/nix/profiles/system-*-link; do
          number="''${link##*/system-}"
          echo "''${number%-link}"
        done | sort -rn
      )

      current=""
      for n in "''${generations[@]}"; do
        if [ "$(readlink -f "/nix/var/nix/profiles/system-$n-link")" = "$toplevel" ]; then
          current="$n"
          break
        fi
      done
      if [ -z "$current" ]; then
        current="''${toplevel#/nix/store/}"
        current="''${current%%-*}"
      fi

      entry "$toplevel" "$current"
      for n in "''${generations[@]:0:${toString cfg.configurationLimit}}"; do
        entry "/nix/var/nix/profiles/system-$n-link" "$n"
      done
      sync -f "$fw"

      {
        cat ${configTxtFile}
        printf 'os_prefix=%s\n' "${generationsDir}/$current/"
      } > "$fw/config.txt.tmp"
      mv "$fw/config.txt.tmp" "$fw/config.txt"
      sync -f "$fw"

      for dir in "$gens"/*; do
        name="$(basename "$dir")"
        if [ -z "''${keep[$name]:-}" ]; then
          echo "removing $dir"
          rm -rf "$dir"
        fi
      done
      rm -rf "$fw/kernel.img" "$fw/initrd" "$fw/cmdline.txt" "$fw/overlays" "$fw"/*.dtb
    '';
  };

  configTxtFile = pkgs.writeText "config.txt" config.hardware.raspberry-pi.config-output;
in
{
  options.hardware.raspberry-pi.boot = {
    enable = lib.mkEnableOption "Raspberry Pi boot management";

    firmwarePath = lib.mkOption {
      type = lib.types.str;
      default = "/boot/firmware";
      description = "Path to the firmware partition (FAT32).";
    };

    firmwarePackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.raspberrypifw;
      defaultText = lib.literalExpression "pkgs.raspberrypifw";
      description = "Raspberry Pi firmware package.";
    };

    configurationLimit = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3;
      description = ''
        Number of the newest system profile generations kept in
        `<firmwarePath>/${generationsDir}/<generation>/` besides the one being
        installed, which `os_prefix` in `config.txt` points at. To roll back when
        the system no longer boots, point `os_prefix` at another generation;
        the rest of `config.txt` stays that of the newest install.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.loader.grub.enable = false;
    boot.loader.generic-extlinux-compatible.enable = lib.mkForce false;

    hardware.raspberry-pi.config.all.options = {
      arm_64bit = {
        enable = true;
        value = 1;
      };
      os_check = {
        enable = true;
        value = 0;
      };
      kernel = {
        enable = true;
        value = "kernel.img";
      };
    };

    hardware.raspberry-pi.config-extra = lib.mkAfter ''
      initramfs initrd followkernel
    '';

    system.build.installBootLoader = lib.getExe installer;
    system.boot.loader.id = "raspberrypi-direct";
    system.boot.loader.kernelFile = config.boot.kernelPackages.kernel.target;
  };
}
