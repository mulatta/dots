#!/usr/bin/env python3
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

CASES = [
    ("cache hit", None),
    ("tracked file edited", 'echo "# $$" >> flake.nix'),
    ("tracked file edited and staged", 'echo "# $$" >> flake.nix && git add flake.nix'),
    ("untracked file added", "echo x > bench-$$.txt"),
]


def current_system() -> str:
    u = os.uname()
    machine = {"arm64": "aarch64"}.get(u.machine, u.machine)
    return f"{machine}-{u.sysname.lower()}"


def link_path(root: Path) -> Path:
    cache = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
    name = str(root).replace("%", "%25").replace("/", "%2F")
    return Path(cache) / "ifmt" / name


def hyperfine(cmd: list[str], cwd: Path, runs: int, prepare: str | None) -> dict:
    with tempfile.NamedTemporaryFile(suffix=".json") as out:
        argv = ["hyperfine", "-N", "--style", "none", "--runs", str(runs)]
        argv += ["--export-json", out.name]
        if prepare is None:
            argv += ["--warmup", "2"]
        else:
            argv += ["--prepare", f"sh -c '{prepare}'"]
        argv.append(" ".join(cmd))
        subprocess.run(argv, cwd=cwd, check=True, stdout=subprocess.DEVNULL)
        result = json.loads(Path(out.name).read_text())["results"][0]
        return result["summary"]["time_wall_clock"]


def reset(tree: Path, ifmt: str) -> None:
    subprocess.run(["git", "reset", "-q", "--hard"], cwd=tree, check=True)
    subprocess.run(["git", "clean", "-fdq"], cwd=tree, check=True)
    subprocess.run(
        [ifmt, "--", "flake.nix"],
        cwd=tree,
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def row(name: str, r: dict) -> str:
    ms = {k: r[k] * 1000 for k in ("mean", "stddev", "min", "max")}
    return (
        f"| {name} | {ms['mean']:.0f} ms | ± {ms['stddev']:.0f} ms "
        f"| {ms['min']:.0f} ms | {ms['max']:.0f} ms |"
    )


def table(rows: list[str]) -> str:
    head = "| Case | Mean | Std dev | Min | Max |\n|---|---|---|---|---|"
    return "\n".join([head, *rows])


def program(link: Path) -> Path:
    treefmt = link / "bin" / "treefmt"
    return treefmt if treefmt.exists() else min((link / "bin").iterdir())


def main() -> int:
    parser = argparse.ArgumentParser(description="Time ifmt against a flake.")
    parser.add_argument("--flake", type=Path, default=Path.cwd())
    parser.add_argument("--ifmt", default="ifmt")
    parser.add_argument("--runs", type=int, default=10)
    parser.add_argument("--nix", action="store_true", help="also time nix fmt")
    parser.add_argument("--json", type=Path, help="write the results here")
    args = parser.parse_args()

    for tool in ("hyperfine", "iets", "git", args.ifmt):
        if shutil.which(tool) is None:
            print(f"bench: {tool} is not on PATH", file=sys.stderr)
            return 1
    ifmt = shutil.which(args.ifmt)
    assert ifmt is not None

    tmp = Path(tempfile.mkdtemp()).resolve()
    tree = tmp / "tree"
    subprocess.run(
        ["git", "worktree", "add", "-q", "--detach", str(tree), "HEAD"],
        cwd=args.flake,
        check=True,
    )
    link = link_path(tree)
    try:
        reset(tree, ifmt)

        results: dict[str, list[dict]] = {"ifmt": [], "nix fmt": [], "hit": []}
        for name, prepare in CASES:
            r = hyperfine([ifmt, "--", "flake.nix"], tree, args.runs, prepare)
            results["ifmt"].append({"name": name, **r})
            reset(tree, ifmt)

        ref = f".#formatter.{current_system()}"
        python = Path(ifmt).read_text().splitlines()[0].removeprefix("#!").split()
        parts = [
            (
                "`iets eval --raw <ref>.outPath`",
                ["iets", "eval", "--raw", ref + ".outPath"],
            ),
            (
                "`iets build -o <link> <ref>`",
                ["iets", "build", "-o", str(tmp / "link"), ref],
            ),
            ("formatter on `flake.nix`", [str(program(link)), "flake.nix"]),
            ("Python start of ifmt", [*python, "-c", "pass"]),
        ]
        for name, cmd in parts:
            results["hit"].append(
                {"name": name, **hyperfine(cmd, tree, args.runs, None)}
            )

        if args.nix:
            runs = max(3, args.runs // 3)
            for name, prepare in CASES:
                r = hyperfine(["nix", "fmt", "--", "flake.nix"], tree, runs, prepare)
                results["nix fmt"].append({"name": name, **r})
                reset(tree, ifmt)

        for title, key in [
            ("ifmt, formatting `flake.nix`", "ifmt"),
            ("Parts of a cache hit", "hit"),
            ("`nix fmt`, formatting `flake.nix`", "nix fmt"),
        ]:
            if results[key]:
                rows = [row(r["name"], r) for r in results[key]]
                print(f"{title}:\n\n{table(rows)}\n")
        if args.json:
            args.json.write_text(json.dumps(results, indent=2) + "\n")
    finally:
        subprocess.run(
            ["git", "worktree", "remove", "--force", str(tree)],
            cwd=args.flake,
            check=False,
        )
        for p in (link, tmp / "link"):
            if p.is_symlink():
                p.unlink()
        shutil.rmtree(tmp, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
