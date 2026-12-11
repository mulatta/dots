{ gitea }:
# gitea's auth-source CLI takes the OIDC secret only as an argument, visible in ps.
gitea.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [
    ./oidc-secret-env.patch
  ];
})
