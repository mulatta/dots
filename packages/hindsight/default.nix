{ hindsight }:
hindsight.overridePythonAttrs (old: {
  patches = (old.patches or [ ]) ++ [
    # Hindsight sends no session headers, so the Codex backend never hits its cache.
    ./codex-cache-headers.patch
  ];
  dependencies = old.dependencies ++ old.optional-dependencies.local-ml;
})
