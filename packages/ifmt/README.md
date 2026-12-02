# ifmt

`ifmt` runs a flake's formatter. It gets the formatter through the evaluation
cache of [iets](https://github.com/numtide/iets), so a run after an edit
evaluates in under a second instead of the several seconds `nix fmt` takes.

```sh
ifmt                  # format the whole tree
ifmt -- a.nix b.py    # format the named files
```

`ifmt` passes formatter arguments through. A leading `--if-present` lets callers skip repositories without a flake or a formatter. Formatter failures keep their exit status. Use `--` before arguments meant for the formatter.

## How a run works

1. `ifmt` walks up from the working directory to the nearest `flake.nix`. It
   stops at the first directory that has a `.git` entry.
2. In the flake directory, `ifmt` runs
   `iets eval --raw .#formatter.<system>.outPath`.
3. If the link for this flake exists and the evaluated path is in the store,
   `ifmt` points the link at that path. Otherwise `ifmt` runs
   `iets build -o <link> .#formatter.<system>`.
4. `ifmt` replaces itself with `<link>/bin/treefmt`. If the formatter has no
   `treefmt`, `ifmt` runs the program in `<link>/bin` that sorts first. The
   formatter starts in the original working directory.

`ifmt` removes `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, and `GIT_PREFIX`
from the environment of `iets`. With those set, `iets` resolves the flake
against the wrong repository. The formatter gets the full environment.

## When ifmt falls back to nix fmt

`ifmt` runs `nix fmt -- <arguments>` in these cases:

- `iets` is not on `PATH`.
- `iets` exits with 3. The flake uses a feature that `iets` lacks, such as
  import from derivation.
- `iets` exits with 1 for a reason other than a missing formatter.

`ifmt` prints the output of `iets` before it falls back. It does not fall back
when the formatter fails to build, because `nix fmt` would run the same build.

`iets nix fmt` cannot replace `ifmt` on darwin. It hands the command to `nix`
when `nix.conf` sets `plugin-files`, and the nix-grpc-store client that
`darwinModules/remote-builder.nix` enables sets it.

## Exit status

| Status     | Meaning                                                                   |
| ---------- | ------------------------------------------------------------------------- |
| 1          | No `flake.nix` was found below the repository root.                       |
| 3          | The flake has no `formatter.<system>`.                                    |
| 100 to 104 | The formatter failed to build. The code is the one `iets build` returned. |
| any other  | The status of the formatter, or of `nix fmt` after a fallback.            |

The formatter can also exit with 1 or 3. Read the output to tell those apart.

## Files

`$XDG_CACHE_HOME/ifmt/<root>` is the link to the formatter of one flake. The
default directory is `~/.cache/ifmt`. `<root>` is the absolute path of the
flake directory, with `%` written as `%25` and `/` as `%2F`.

`iets build -o` registers the link as an indirect garbage collector root, and
the root follows the link. The formatter therefore stays in the store after
`ifmt` points the link somewhere else. You can delete a link. The next run
makes it again with `iets build`.

## Tests

Run the tests from this directory:

```sh
python3 -m unittest test_ifmt
```

The tests put fake `iets`, `nix`, and formatter programs on `PATH`. The
package build runs them too.

## Speed

![Bar charts. ifmt takes 109 ms on a cache hit and 846 ms after an edit. nix fmt takes 393 ms and 4.41 s. On a hit, iets eval takes 52 ms and iets build 236 ms.](bench/results.svg)

The charts show one run of `bench/bench.py` on this repository. Each case
formats `flake.nix`. Other machines give other numbers.
[`bench/results.json`](bench/results.json) holds the means, deviations, and
ranges.

### Why ifmt evaluates instead of building

A cache hit of `iets build` takes 236 ms, more than four times the 52 ms of
`iets eval`. Run `iets build --timings -o <link> .#formatter.<system>` to see
the split. On a hit, the build connects to the nix daemon for about 150 ms. It
also loads the 6,217 derivations of the formatter from the cache for about
110 ms.

`ifmt` skips both when the formatter is already in the store. It evaluates the
out path and points the existing link at that path. It builds only when the
path is missing, which happens after the formatter's definition changed. A hit
then costs the evaluation, the Python start, and the formatter itself.

### Why an edit costs almost a second

`iets` treats the git working tree of the flake as one unit. When you edit or
stage a tracked file, `iets` evaluates the formatter again. It does so even
when the formatter reads no file of the tree. A flake whose formatter is a bare
`derivation` behaves the same way, so the cost comes from `iets` and not from
this repository.

The new evaluation takes about 0.8 s. Run
`iets build --timings --no-tracing-cache -o <link> .#formatter.<system>` to
measure it alone. In this repository it creates 11,317 derivations, because the
formatter goes through flake-parts and treefmt-nix.

An untracked file is not part of a git flake, so adding one keeps the cache
entry.

### Compared with nix fmt

`nix fmt` has its own evaluation cache, which answers in 393 ms while the tree
is clean. After an edit, the tree is dirty and Nix turns that cache off. Every
run then evaluates again and copies the tree to the store, which takes about
4.4 s. `ifmt` keeps its cache across edits, so the same case takes 0.85 s.

The benchmark does not time a formatter that changed. That case needs a real
build, and its cost depends on what the formatter is built from.

### Run the benchmark

`bench/bench.py` needs `ifmt`, `iets`, `git`, and `hyperfine` on `PATH`. Home
Manager installs `ifmt` and `iets`. Run these commands from the root of this
repository:

```sh
nix shell nixpkgs#hyperfine -c packages/ifmt/bench/bench.py --nix --json packages/ifmt/bench/results.json
packages/ifmt/bench/plot.py
```

`bench.py` checks out `HEAD` into a temporary git worktree, so it does not
change your files. Before each run, `hyperfine --prepare` puts the worktree into
the state that the case names. Each case starts from a clean worktree and a warm
`iets` cache. `--nix` adds `nix fmt`, which runs a third as often and at least 3
times. `bench.py` prints the results as Markdown tables.

`plot.py` reads `results.json` and writes `results.svg` next to it. The SVG
switches to dark colors when the viewer prefers a dark color scheme. `plot.py`
uses only the Python standard library.
