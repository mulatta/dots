#!/usr/bin/env python3
import os
import sys

NO_FORMATTER = 3


def flake_root() -> str | None:
    d = os.getcwd()
    while True:
        if os.path.exists(os.path.join(d, "flake.nix")):
            return d
        parent = os.path.dirname(d)
        if os.path.exists(os.path.join(d, ".git")) or parent == d:
            return None
        d = parent


def current_system() -> str:
    u = os.uname()
    machine = {"arm64": "aarch64"}.get(u.machine, u.machine)
    return f"{machine}-{u.sysname.lower()}"


def link_path(root: str) -> str:
    cache = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
    name = root.replace("%", "%25").replace("/", "%2F")
    return os.path.join(cache, "ifmt", name)


GIT_VARIABLES = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX")
FALLBACK = (1, 3)


def iets(link: str, *args: str) -> tuple[int, str, str]:
    out, log = f"{link}.{os.getpid()}.out", f"{link}.{os.getpid()}.log"
    flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC
    redirect = [
        (os.POSIX_SPAWN_OPEN, 1, out, flags, 0o600),
        (os.POSIX_SPAWN_OPEN, 2, log, flags, 0o600),
    ]
    env = {k: v for k, v in os.environ.items() if k not in GIT_VARIABLES}
    try:
        pid = os.posix_spawnp("iets", ["iets", *args], env, file_actions=redirect)
        status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
        with open(out) as o, open(log) as e:
            return status, o.read().strip(), e.read()
    except FileNotFoundError:
        return -1, "", ""
    finally:
        for f in (out, log):
            if os.path.exists(f):
                os.unlink(f)


def point(link: str, path: str) -> None:
    if os.readlink(link) == path:
        return
    tmp = f"{link}.{os.getpid()}"
    os.symlink(path, tmp)
    os.replace(tmp, link)


def program(link: str) -> str:
    bindir = os.path.join(link, "bin")
    treefmt = os.path.join(bindir, "treefmt")
    if os.path.exists(treefmt):
        return treefmt
    return os.path.join(bindir, min(os.listdir(bindir)))


def main() -> int:
    args = sys.argv[1:]
    optional = args[:1] == ["--if-present"]
    if optional:
        args = args[1:]
    if args[:1] == ["--"]:
        args = args[1:]
    cwd = os.getcwd()
    root = flake_root()
    if root is None:
        print("ifmt: no flake.nix up to the repository root", file=sys.stderr)
        return 0 if optional else 1
    link = link_path(root)
    os.makedirs(os.path.dirname(link), exist_ok=True)
    ref = f".#formatter.{current_system()}"
    os.chdir(root)
    attribute = ref[2:] + ".outPath"
    status, path, log = iets(link, "eval", "--raw", ".#" + attribute)
    if status == 1 and any(
        "does not provide attribute" in line and line.endswith(f"'{attribute}'")
        for line in log.splitlines()
    ):
        print(f"ifmt: no formatter defined in {root}", file=sys.stderr)
        return 0 if optional else NO_FORMATTER
    if status == 0 and os.path.islink(link) and os.path.exists(path):
        point(link, path)
    elif status == 0:
        status, _, log = iets(link, "build", "-o", link, ref)
    os.chdir(cwd)
    if status == 0:
        exe = program(link)
        os.execv(exe, [os.path.basename(exe), *args])
    sys.stderr.write(log)
    if status > 0 and status not in FALLBACK:
        return status
    if status > 0:
        print("ifmt: iets failed, falling back to nix fmt", file=sys.stderr)
    os.execvp("nix", ["nix", "fmt", "--", *args])


if __name__ == "__main__":
    sys.exit(main())
