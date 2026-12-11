{ dbus-broker }:
# NixOS lists one service file under two D-Bus dirs: NixOS/nixpkgs#549241, bus1/dbus-broker#474
dbus-broker.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [
    ./same-file-duplicate.patch
  ];
})
