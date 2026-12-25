{ pkgs, lib, ... }:
{
  home.packages = [ pkgs.keymapp ] ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [ pkgs.macism ];

  # Karabiner replaces a symlinked karabiner.json with a regular file at runtime.
  home.activation.karabiner = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      karabiner_dir="$HOME/.config/karabiner"
      target="$karabiner_dir/karabiner.json"
      run mkdir -p "$karabiner_dir"

      if ! cmp -s "${./karabiner.json}" "$target"; then
        run cp -f "${./karabiner.json}" "$target"

        karabiner="/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli"
        if [[ -x "$karabiner" ]]; then
          run "$karabiner" --select-profile "$("$karabiner" --show-current-profile-name)"
        fi
      fi
    ''
  );
}
