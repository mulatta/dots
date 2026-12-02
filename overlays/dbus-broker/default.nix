_final: prev: {
  # NixOS lists both the system profile and some packages as D-Bus service
  # directories, so the launcher finds one service file through two paths and
  # logs every repeat at error level. The patch skips the warning only when both
  # paths resolve to the same file; NixOS/nixpkgs#549241 and
  # bus1/dbus-broker#474 are open and neither has a merged fix.
  dbus-broker = prev.dbus-broker.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ./same-file-duplicate.patch
    ];
  });
}
