{ miniflux }:
# custom.js needs a named Trusted Types policy upstream 2.3.6 lacks; see README.md.
miniflux.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [
    ./allow-highlight-trusted-type.patch
  ];
  # nixpkgs' tests run its own unpatched package, so they do not test this one.
  passthru = old.passthru // {
    tests = { };
  };
})
