import base64
import json
import logging
import re
import shutil
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
from collections.abc import Callable, Generator, Iterable, Mapping, Sequence
from contextlib import ExitStack, contextmanager
from dataclasses import dataclass, replace
from datetime import UTC, datetime
from functools import cache
from pathlib import Path
from typing import Any, Literal, NoReturn, final

import yaml
from clan_cli.secrets.sops import decrypt_file_raw, load_age_plugins
from clan_lib.cmd import Log, RunOpts
from clan_lib.custom_logger import setup_logging
from clan_lib.errors import ClanCmdError, ClanError, CmdOut
from clan_lib.flake import Flake
from clan_lib.machines.machines import Machine
from clan_lib.ssh.remote import Remote
from clan_lib.vars.get import get_machine_var
from invoke.context import Context
from invoke.exceptions import Exit
from invoke.tasks import task

ROOT = Path(__file__).parent.resolve()


@dataclass(frozen=True)
class SopsFile:
    path: Path
    key: str | None = None


@dataclass(frozen=True)
class ClanVar:
    machine: str
    var: str


type SecretRef = SopsFile | ClanVar


@dataclass(frozen=True)
class Field:
    name: str
    length: int | None
    kind: str | None

    def row(self) -> str:
        length = None if self.length is None else str(self.length)
        return "\t".join(part for part in (self.name, length, self.kind) if part)


@final
class Plaintext:
    __slots__ = ("_value",)

    def __init__(self, value: bytes) -> None:
        self._value = value

    def __repr__(self) -> str:
        return f"Plaintext(<redacted>, {len(self._value)} bytes)"

    __str__ = __repr__


ENC = re.compile(
    r"ENC\[AES256_GCM,data:(?P<data>[^,]*),iv:[^,]*,tag:[^,]*,type:(?P<type>\w+)\]"
)
DOTENV_LINE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
DOTENV_PAIR = re.compile(r"(?P<key>[A-Z_][A-Z0-9_]*)=(?P<value>.*[^=].*)")
HEX = re.compile(r"[0-9a-fA-F]+")
BASE64 = re.compile(r"[A-Za-z0-9+/]+={0,2}")


def _fail(message: str) -> NoReturn:
    raise Exit(message)


@cache
def _flake() -> Flake:
    return Flake(str(ROOT))


def _key(ref: SecretRef) -> str | None:
    return ref.key if isinstance(ref, SopsFile) else None


def _path(ref: SecretRef) -> Path:
    if isinstance(ref, SopsFile):
        path = ref.path / "secret" if ref.path.is_dir() else ref.path
    else:
        try:
            var = get_machine_var(Machine(ref.machine, _flake()), ref.var)
        except ClanError as error:
            _fail(str(error))
        if not var.secret:
            _fail(f"{ref.var} is public; `clan vars list {ref.machine}` prints it")
        if var._store is None or var._generator is None:
            _fail(f"{ref.var} has no store")
        path = var._store.directory(var._generator.key, var.name) / "secret"
    if not path.is_file():
        _fail(f"{path} does not exist")
    return path


def _format(path: Path) -> str:
    return {".yaml": "yaml", ".yml": "yaml", ".env": "dotenv"}.get(path.suffix, "json")


def _encrypted(path: Path) -> dict[str, Any]:
    fmt = _format(path)
    try:
        text = path.read_text()
    except UnicodeDecodeError:
        text = ""
    if fmt == "dotenv":
        return {
            key: value
            for line in text.splitlines()
            if DOTENV_LINE.match(line) and not line.startswith("sops_")
            for key, _, value in [line.partition("=")]
        }
    try:
        document = yaml.safe_load(text) if fmt == "yaml" else json.loads(text)
    except (yaml.YAMLError, ValueError):
        document = None
    if not isinstance(document, dict) or "sops" not in document:
        _fail(f"{path} is not a sops file")
    return {str(key): value for key, value in document.items() if key != "sops"}


def _is_blob(path: Path, document: dict[str, Any]) -> bool:
    return _format(path) == "json" and set(document) == {"data"}


def _decrypted(path: Path, raw: bytes) -> dict[str, Any]:
    fmt = _format(path)
    try:
        if fmt == "dotenv":
            document = {
                key: value.replace("\\n", "\n")
                for key, _, value in (
                    line.partition("=") for line in raw.decode().split("\n")
                )
                if key and not key.startswith("#")
            }
        else:
            document = yaml.safe_load(raw) if fmt == "yaml" else json.loads(raw)
    except (yaml.YAMLError, ValueError):
        document = None
    if not isinstance(document, dict):
        _fail(f"{path} did not decrypt to {fmt}")
    return document


def _leaves(node: Any, prefix: str = "") -> list[tuple[str, Any]]:
    items: list[tuple[Any, Any]]
    if isinstance(node, dict):
        items = list(node.items())
    elif isinstance(node, list):
        items = list(enumerate(node))
    else:
        return [(prefix, node)]
    return [
        leaf
        for key, value in items
        for leaf in _leaves(value, f"{prefix}.{key}" if prefix else str(key))
    ]


def _leaf(leaves: list[tuple[str, Any]], key: str) -> Any:
    for name, value in leaves:
        if name == key:
            return value
    _fail(f"no leaf {key}")


def _ciphertext(name: str, value: Any) -> Field:
    match = ENC.fullmatch(value) if isinstance(value, str) else None
    if match is None:
        return Field(name, None, "unencrypted")
    return Field(name, len(base64.b64decode(match["data"])), match["type"])


def _kind(text: str) -> str:
    if text.startswith("-----BEGIN "):
        return "pem"
    if "\n" in text:
        return "multiline"
    if not text.isprintable():
        return "binary"
    if HEX.fullmatch(text):
        return "hex"
    if len(text) % 4 == 0 and BASE64.fullmatch(text) and re.search(r"[+/=]", text):
        return "base64"
    return "printable"


def _plain(name: str, value: Any) -> Field:
    if isinstance(value, bool):
        return Field(name, len(str(value).lower()), "bool")
    if isinstance(value, int | float):
        return Field(name, len(str(value)), type(value).__name__)
    if value is None:
        return Field(name, 0, "null")
    return Field(name, len(str(value).encode()), _kind(str(value)))


def _opaque(content: bytes) -> list[Field]:
    try:
        text = content.decode()
    except UnicodeDecodeError:
        return [
            Field("format", None, "binary"),
            Field("bytes", len(content), None),
            Field("kind", None, "binary"),
        ]
    lines = text.splitlines()
    entries = [line for line in lines if line and not line.startswith("#")]
    pairs = [pair for line in entries if (pair := DOTENV_PAIR.fullmatch(line))]
    if lines and len(pairs) == len(entries):
        return [Field("format", None, "dotenv")] + [
            _plain(pair["key"], pair["value"]) for pair in pairs
        ]
    try:
        document = json.loads(text)
    except ValueError:
        document = None
    if isinstance(document, dict):
        return [Field("format", None, "json")] + [
            _plain(key, value) for key, value in _leaves(document)
        ]
    return [
        Field("format", None, "binary"),
        Field("bytes", len(content), None),
        Field("lines", len(lines), None),
        Field("kind", None, _kind(text.removesuffix("\n"))),
    ]


def inspect(ref: SecretRef) -> list[Field]:
    path = _path(ref)
    document = _encrypted(path)
    key = _key(ref)
    if key is not None:
        return [_ciphertext(key, _leaf(_leaves(document), key))]
    if _is_blob(path, document):
        length = _ciphertext("data", document["data"]).length
        return [Field("format", None, "binary"), Field("bytes", length, None)]
    return [Field("format", None, _format(path))] + [
        _ciphertext(name, value) for name, value in _leaves(document)
    ]


def inspect_decrypted(ref: SecretRef) -> list[Field]:
    secret = reveal(ref)
    key = _key(ref)
    if key is not None:
        return [_plain(key, secret._value.decode())]
    path = _path(ref)
    if _is_blob(path, _encrypted(path)):
        fields = _opaque(secret._value)
        if fields[0].name == "format":
            return fields
        return [Field("format", None, "binary"), *fields]
    return [Field("format", None, _format(path))] + [
        _plain(name, value) for name, value in _leaves(_decrypted(path, secret._value))
    ]


def reveal(ref: SecretRef) -> Plaintext:
    path = _path(ref)
    key = _key(ref)
    if key is not None:
        _leaf(_leaves(_encrypted(path)), key)
    try:
        raw = decrypt_file_raw(path, load_age_plugins(_flake()))
    except ClanCmdError as error:
        reason = error.cmd.stderr.strip().splitlines()[-1:]
        _fail(f"sops could not decrypt {path}: {' '.join(reason)}")
    except ClanError as error:
        _fail(str(error))
    if key is None:
        return Plaintext(raw)
    value = _leaf(_leaves(_decrypted(path, raw)), key)
    if isinstance(value, bool):
        value = str(value).lower()
    return Plaintext(b"" if value is None else str(value).encode())


def send_stdin(secret: Plaintext, remote: Remote, cmd: list[str]) -> None:
    remote.run(
        cmd,
        RunOpts(input=secret._value, sensitive_input=True, log=Log.NONE),
        control_master=False,
    )


@dataclass(frozen=True)
class InitrdUnlock:
    key: ClanVar
    address: str
    port: int = 2222
    jump: str = "root@malt.x"
    host_key: str = "initrd-ssh/id_ed25519.pub"


UNLOCK: dict[str, InitrdUnlock] = {
    "citra": InitrdUnlock(key=ClanVar("citra", "zfs/key"), address="192.168.35.114"),
}


@task
def inspect_secret(
    _: Context, target: str, var: str = "", decrypt: bool = False
) -> None:
    """Print key names, lengths and kinds of a secret, never its value."""
    ref = ClanVar(target, var) if var else SopsFile(Path(target))
    for field in inspect_decrypted(ref) if decrypt else inspect(ref):
        print(field.row())


AGENT = "systemd-tty-ask-password-agent"
PROBE = {"BatchMode": "yes", "ConnectTimeout": "5"}
PROBE_SECONDS = 15
READBACK_ATTEMPTS = 5
READBACK_SECONDS = 3
POLL_SECONDS = 2


@contextmanager
def _initrd(machine: str, entry: InitrdUnlock) -> Generator[Remote]:
    try:
        var = get_machine_var(Machine(machine, _flake()), entry.host_key)
        public = b"" if var.secret else var.value
    except (ClanError, ValueError) as error:
        _fail(f"cannot pin the initrd host key of {machine}: {error}")
    fields = public.decode(errors="replace").split()
    if len(fields) < 2 or not fields[0].startswith("ssh-"):
        _fail(f"{entry.host_key} of {machine} is not a public ssh host key")
    with tempfile.TemporaryDirectory(prefix="initrd-") as tmp:
        known_hosts = Path(tmp) / "known_hosts"
        known_hosts.write_text(
            f"[{entry.address}]:{entry.port} {' '.join(fields[:2])}\n"
        )
        yield Remote(
            address=entry.address,
            port=entry.port,
            host_key_check="strict",
            ssh_options={
                **PROBE,
                "UserKnownHostsFile": str(known_hosts),
                "GlobalKnownHostsFile": "/dev/null",
                "ProxyJump": entry.jump,
                "ControlPath": "none",
            },
        )


def _ssh(remote: Remote, cmd: list[str]) -> CmdOut | None:
    try:
        out = remote.run(
            cmd,
            RunOpts(check=False, log=Log.NONE, timeout=PROBE_SECONDS),
            quiet=True,
            control_master=False,
        )
    except ClanCmdError:
        return None
    if "Host key verification failed." in out.stderr:
        _fail(f"{remote.target}: host key verification failed")
    return out


def _answer(remote: Remote, cmd: list[str]) -> str | None:
    out = _ssh(remote, cmd)
    return out.stdout if out is not None and out.returncode == 0 else None


def _asks(initrd: Remote) -> str | None:
    return "" if _answer(initrd, [AGENT, "--list"]) else None


def _booted(target: Remote) -> str | None:
    out = _answer(target, ["readlink", "/run/booted-system"])
    return None if out is None else out.strip()


def _send_key(machine: str, entry: InitrdUnlock, initrd: Remote) -> str:
    try:
        send_stdin(reveal(entry.key), initrd, [AGENT])
    except ClanCmdError as error:
        reason = error.cmd.stderr.strip().splitlines()[-1:]
        _fail(f"{AGENT} on {machine} failed: {' '.join(reason)}")
    return ""


@dataclass(frozen=True)
class Step:
    name: str
    done: Callable[[], str | None]


def _run_steps(machine: str, steps: list[Step], timeout: int) -> None:
    deadline = time.monotonic() + timeout
    for step in steps:
        while (detail := step.done()) is None:
            if time.monotonic() >= deadline:
                _fail(f"{machine}: timed out after {timeout}s waiting for {step.name}")
            time.sleep(POLL_SECONDS)
        print(f"{machine}: {step.name} {detail}".rstrip(), flush=True)


def _request_reboot(target: Remote) -> str:
    out = _ssh(target, ["systemctl", "reboot"])
    if out is not None and out.returncode not in (0, 255):
        _fail(f"systemctl reboot failed: {out.stderr.strip()}")
    return ""


@task
def unlock(_: Context, machine: str) -> None:
    """Hand a machine's disk passphrase to its initrd over ssh."""
    entry = UNLOCK.get(machine)
    if entry is None:
        _fail(f"{machine} has no initrd unlock; known: {', '.join(UNLOCK)}")
    with _initrd(machine, entry) as initrd:
        if _asks(initrd) is None:
            _fail(
                f"{machine}: no initrd at {entry.address}:{entry.port} asks for a key"
            )
        _send_key(machine, entry, initrd)
    print(f"{machine}: unlock")


@task
def reboot(_: Context, machine: str, timeout: int = 600) -> None:
    """Reboot a machine, unlock its initrd if it has one, and wait until it is back."""
    target = _reachable(machine, "rebooted")
    entry = UNLOCK.get(machine)
    with ExitStack() as stack:
        steps = [
            Step("reboot", lambda: _request_reboot(target)),
            Step("down", lambda: "" if _answer(target, ["true"]) is None else None),
        ]
        if entry is not None:
            initrd = stack.enter_context(_initrd(machine, entry))
            steps += [
                Step("initrd", lambda: _asks(initrd)),
                Step("unlock", lambda: _send_key(machine, entry, initrd)),
            ]
        steps.append(Step("up", lambda: _booted(target)))
        _run_steps(machine, steps, timeout)


PROFILE = "/nix/var/nix/profiles/system"
STAGED = "/run/next-system"
RUNNING = "/run/current-system"
BOOTED = "/run/booted-system"
KERNEL = re.compile(r"linux-(?P<version>[\w.-]+?)/")
# A fixed unit name makes systemd refuse a second switch while one runs.
SWITCH_UNIT = "inv-switch"

NIXBOT = "https://nixbot.mulatta.io"
NIXBOT_REPO = "github/mulatta/dots"
GITHUB_REPO = "mulatta/dots"
SYSTEMS = ("x86_64-linux", "aarch64-linux")
NEW_GENERATOR = re.compile(
    r"^\+.*(vars\.generators|\bgenerators\.\S+\s*=)", re.MULTILINE
)


@dataclass(frozen=True)
class Build:
    number: int
    commit: str
    path: str
    pr: int | None


@dataclass(frozen=True)
class Origin:
    kind: Literal["main", "behind", "pr", "outside"]
    build: Build | None = None


def origin(path: str, main: str | None, history: Sequence[Build]) -> Origin:
    if main is not None and path == main:
        return Origin("main")
    for build in history:
        if build.path == path:
            return Origin("behind" if build.pr is None else "pr", build)
    return Origin("outside")


@dataclass(frozen=True)
class Generation:
    number: int
    created: str
    kernel: str
    current: bool


def parse_generations(text: str) -> list[Generation]:
    try:
        listed = json.loads(text)
    except ValueError:
        _fail("nixos-rebuild list-generations printed no JSON")
    generations = sorted(
        (
            Generation(
                number=int(entry["generation"]),
                created=str(entry["date"])[:16],
                kernel=str(entry.get("kernelVersion", "?")),
                current=bool(entry["current"]),
            )
            for entry in listed
        ),
        key=lambda g: g.number,
    )
    if not any(g.current for g in generations):
        _fail("no system generation is marked current")
    return generations


type Summary = dict[str, Any]


def _added(head: Sequence[Any], base: Sequence[Any]) -> list[str]:
    return [str(item) for item in head if item not in base]


def _differing(base: dict[str, Any], head: dict[str, Any]) -> list[str]:
    return sorted(
        key for key in base.keys() | head.keys() if base.get(key) != head.get(key)
    )


def impact_sections(base: Summary, head: Summary) -> list[tuple[str, list[str]]]:
    b, h = base, head
    sections = [
        ("units added", sorted(h["units"].keys() - b["units"].keys())),
        ("units removed", sorted(b["units"].keys() - h["units"].keys())),
        (
            "units changed (restart or reload on switch)",
            sorted(
                unit
                for unit, path in h["units"].items()
                if unit in b["units"] and b["units"][unit] != path
            ),
        ),
        ("tcp ports opened to every interface", _added(h["tcp"], b["tcp"])),
        ("udp ports opened to every interface", _added(h["udp"], b["udp"])),
        ("ports closed", _added(b["tcp"], h["tcp"]) + _added(b["udp"], h["udp"])),
        (
            "interface ports changed",
            [
                f"{name}: tcp {ports.get('tcp', [])} udp {ports.get('udp', [])}"
                for name in _differing(b["interfaces"], h["interfaces"])
                for ports in [h["interfaces"].get(name, {})]
            ],
        ),
        ("input rules added", _added(h["rules"], b["rules"])),
        ("input rules removed", _added(b["rules"], h["rules"])),
        ("forward rules added", _added(h["forward"], b["forward"])),
        ("forward rules removed", _added(b["forward"], h["forward"])),
        (
            "nftables tables added, removed, or changed",
            _differing(b["tables"], h["tables"]),
        ),
        ("vhosts added", _added(h["vhosts"], b["vhosts"])),
        ("vhosts removed", _added(b["vhosts"], h["vhosts"])),
        ("state folders added", _added(h["state"], b["state"])),
        (
            "NixOS containers changed (all their units restart)",
            _differing(b["containers"], h["containers"]),
        ),
        (
            "OCI images changed (not in diff-closures)",
            [
                f"{name}: {b['oci'].get(name, 'none')} -> {h['oci'].get(name, 'none')}"
                for name in _differing(b["oci"], h["oci"])
            ],
        ),
        ("certificate names added", _added(h["names"], b["names"])),
    ]
    return [(title, lines) for title, lines in sections if lines]


def touches_vars(paths: Sequence[str], diff: str) -> bool:
    return any(path.startswith("vars/") for path in paths) or bool(
        NEW_GENERATOR.search(diff)
    )


def rollback_target(generations: Sequence[Generation], to: int) -> Generation:
    current = next(g for g in generations if g.current)
    if to:
        found = next((g for g in generations if g.number == to), None)
        if found is None:
            _fail(f"generation {to} is not on the machine")
        if found.current:
            _fail(f"generation {to} is the current one")
        return found
    older = [g for g in generations if g.number < current.number]
    if not older:
        _fail(f"no generation is older than {current.number}")
    return max(older, key=lambda g: g.number)


def main_build(
    items: Sequence[dict[str, Any]], head: str, trees: Mapping[str, str]
) -> int:
    pushes = [item for item in items if item.get("pr_number") is None]
    if not pushes:
        _fail("nixbot has no green main build")
    same = [item for item in pushes if trees.get(item["commit_sha"]) == trees[head]]
    if not same:
        latest = max(pushes, key=lambda item: int(item["number"]))
        _fail(
            f"main's head {head[:10]} has no green build of its tree yet; the latest green one "
            f"is {latest['number']} ({str(latest['commit_sha'])[:10]})"
        )
    return int(max(same, key=lambda item: int(item["number"]))["number"])


def _trees(commits: Iterable[str]) -> dict[str, str]:
    def known() -> dict[str, str]:
        out = subprocess.run(
            ["git", "cat-file", "--batch-check=%(rest) %(objectname)"],
            cwd=ROOT,
            input="".join(f"{commit}^{{tree}} {commit}\n" for commit in wanted),
            capture_output=True,
            text=True,
            check=False,
        )
        pairs = (line.split() for line in out.stdout.splitlines())
        return {pair[0]: pair[1] for pair in pairs if pair[1] != "missing"}

    wanted = sorted(set(commits))
    trees = known()
    for commit in set(wanted) - trees.keys():
        subprocess.run(
            ["git", "fetch", "--quiet", "origin", commit],
            cwd=ROOT,
            check=False,
            capture_output=True,
        )
    return known()


def _green_main_build(head: str) -> int:
    items = _api("builds?status=succeeded")["items"]
    trees = _trees(
        [head, *(item["commit_sha"] for item in items if item.get("pr_number") is None)]
    )
    if head not in trees:
        _fail(f"cannot read the tree of main's head {head[:10]}")
    return main_build(items, head, trees)


def _local(cmd: list[str], cwd: Path = ROOT) -> None:
    code = subprocess.run(cmd, cwd=cwd, check=False).returncode
    if code != 0:
        _fail(f"`{' '.join(cmd)}` exited {code}")


def _output(cmd: list[str], cwd: Path = ROOT) -> str:
    out = subprocess.run(cmd, cwd=cwd, check=False, capture_output=True, text=True)
    if out.returncode != 0:
        reason = out.stderr.strip().splitlines()[-1:]
        _fail(f"`{' '.join(cmd[:3])}` failed: {' '.join(reason)}")
    return out.stdout


def _eval(ref: str, apply: str) -> Any:
    return json.loads(_output(["nix", "eval", "--json", ref, "--apply", apply]))


@cache
def _tags() -> dict[str, list[str]]:
    return _eval(
        f"{ROOT}#clan.inventory.machines", "builtins.mapAttrs (_: m: m.tags or [ ])"
    )


def _refuse_retired(machine: str, action: str) -> None:
    if "retired" in _tags().get(machine, []):
        _fail(f"{machine} is retired; nothing was {action}")


def _fetch(url: str) -> str:
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            return response.read().decode()
    except urllib.error.URLError as error:
        _fail(f"{url}: {error}")


def _api(path: str) -> Any:
    return json.loads(_fetch(f"{NIXBOT}/api/repos/{NIXBOT_REPO}/{path}"))


def _main_output(machine: str) -> tuple[str, str]:
    for system in SYSTEMS:
        attr = f"checks.{system}.nixos-{machine}"
        url = f"{NIXBOT}/nix-outputs/{NIXBOT_REPO}/main/{attr}"
        try:
            with urllib.request.urlopen(url, timeout=30) as response:
                return attr, response.read().decode().strip()
        except urllib.error.HTTPError as error:
            if error.code != 404:
                _fail(f"{url}: {error}")
        except urllib.error.URLError as error:
            _fail(f"{url}: {error}")
    _fail(f"nixbot has no main build of nixos-{machine}")


def _history(attr: str) -> list[Build]:
    return [
        Build(
            number=int(entry["build_number"]),
            commit=str(entry["commit_sha"]),
            path=str(entry["outputs"]["out"]),
            pr=None,
        )
        for entry in _api(f"attrs/{attr}")
        if entry.get("status") == "succeeded" and entry.get("outputs", {}).get("out")
    ]


def _with_pr(found: Origin) -> Origin:
    if found.kind != "behind" or found.build is None:
        return found
    pr = _api(f"builds/{found.build.number}")["build"].get("pr_number")
    if pr is None:
        return found
    return Origin("pr", replace(found.build, pr=int(pr)))


def _pr_state(pr: int) -> str:
    out = _output(
        [
            "gh",
            "pr",
            "view",
            str(pr),
            "--repo",
            GITHUB_REPO,
            "--json",
            "state",
            "-q",
            ".state",
        ]
    )
    return out.strip().lower()


def _describe(found: Origin) -> str:
    build = found.build
    if found.kind == "main" or build is None:
        return (
            "latest main build"
            if found.kind == "main"
            else "outside CI: no match in nixbot's recent builds"
        )
    if found.kind == "pr":
        return f"PR #{build.pr} build {build.number} ({_pr_state(build.pr or 0)})"
    return f"behind: main build {build.number} ({build.commit[:10]})"


def _reachable(machine: str, action: str) -> Remote:
    _refuse_retired(machine, action)
    try:
        target = Machine(machine, _flake()).target_host()
    except ClanError as error:
        _fail(str(error))
    target = target.override(ssh_options={**target.ssh_options, **PROBE})
    if _booted(target) is None:
        _fail(f"{machine} does not answer at {target.target}; nothing was {action}")
    return target


def _nixos(machine: str, action: str) -> Remote:
    target = _reachable(machine, action)
    if (
        _answer(target, ["test", "-x", f"{PROFILE}/bin/switch-to-configuration"])
        is None
    ):
        _fail(f"{machine} is not NixOS; nix-darwin rolls back with darwin-rebuild")
    return target


def _generations(machine: str, target: Remote) -> list[Generation]:
    listed = _answer(target, ["nixos-rebuild", "list-generations", "--json"])
    if listed is None:
        _fail(f"{machine}: cannot list its system generations")
    return parse_generations(listed)


def _resolve(target: Remote, path: str) -> str | None:
    out = _answer(target, ["readlink", "-f", path])
    return None if out is None else out.strip()


def _kernel_version(path: str) -> str:
    match = KERNEL.search(path)
    return path if match is None else match["version"]


def _stream(machine: str, target: Remote, cmd: list[str]) -> int:
    out = target.run(
        cmd, RunOpts(check=False, log=Log.BOTH, prefix=machine), control_master=False
    )
    return out.returncode


def _activate(machine: str, target: Remote, system: str) -> None:
    if _switch(machine, target, system, "boot") != 0:
        _fail(f"{machine}: switch-to-configuration boot failed; nothing was switched")
    if _switch(machine, target, system, "switch") != 0:
        print(f"{machine}: switch-to-configuration switch failed")


def _switch(machine: str, target: Remote, system: str, action: str) -> int:
    # systemd-run keeps the switch going if ssh drops, as clan machines update does.
    return _stream(
        machine,
        target,
        [
            "systemd-run",
            "--pipe",
            "--wait",
            "--quiet",
            "--collect",
            "--no-ask-password",
            "--service-type=exec",
            f"--unit={SWITCH_UNIT}",
            "-E",
            "LOCALE_ARCHIVE",
            "--",
            f"{system}/bin/switch-to-configuration",
            action,
        ],
    )


def _running_after_switch(target: Remote) -> str | None:
    for _ in range(READBACK_ATTEMPTS):
        running = _resolve(target, RUNNING)
        if running is not None:
            return running
        time.sleep(READBACK_SECONDS)
    return None


def _report_switch(machine: str, target: Remote, system: str, back: str) -> None:
    running = _running_after_switch(target)
    if running is None:
        _fail(f"{machine}: cannot read what it runs after the switch; {back}")
    if running != system:
        _fail(f"{machine}: it does not run {system} after the switch; {back}")
    failed = (
        _answer(target, ["systemctl", "--failed", "--no-legend", "--plain"]) or ""
    ).split("\n")
    units = [line.split()[0] for line in failed if line.strip()]
    print(f"{machine}: running {system}, failed units: {', '.join(units) or 'none'}")
    new_kernel = _resolve(target, f"{system}/kernel")
    booted_kernel = _resolve(target, f"{BOOTED}/kernel")
    if new_kernel is None or booted_kernel is None:
        print(f"{machine}: cannot tell whether the kernel needs a reboot")
    elif new_kernel != booted_kernel:
        print(
            f"{machine}: kernel {_kernel_version(booted_kernel)} -> "
            f"{_kernel_version(new_kernel)} takes effect after `inv reboot {machine}`"
        )


@task
def state(_: Context, machine: str) -> None:
    """Show a machine's built, staged, running and booted systems and where each came from."""
    target = _nixos(machine, "read")
    attr, main = _main_output(machine)
    history = _history(attr)
    print(machine)
    print(f"  built    {main}  latest main build")
    for layer, path in (("staged", STAGED), ("running", RUNNING)):
        system = _resolve(target, path)
        if system is None:
            print(f"  {layer:<8} none")
            continue
        print(
            f"  {layer:<8} {system}  {_describe(_with_pr(origin(system, main, history)))}"
        )
    running_kernel = _resolve(target, f"{RUNNING}/kernel")
    booted_kernel = _resolve(target, f"{BOOTED}/kernel")
    if running_kernel and booted_kernel:
        kernel = _kernel_version(booted_kernel)
        if running_kernel == booted_kernel:
            print(f"  booted   kernel {kernel}, same as running")
        else:
            print(
                f"  booted   kernel {kernel}; running needs "
                f"{_kernel_version(running_kernel)}, so a reboot is pending"
            )
    current = next(g for g in _generations(machine, target) if g.current)
    print(f"  switched generation {current.number} at {current.created}")


@task
def prefetch(_: Context, machine: str, timeout: int = 1800) -> None:
    """Fetch main's CI build into /run/next-system now and wait until it is there."""
    target = _nixos(machine, "prefetched")
    out = target.run(
        ["systemctl", "start", "update-prefetch.service"],
        RunOpts(check=False, log=Log.NONE, timeout=timeout),
        control_master=False,
    )
    if out.returncode != 0:
        _fail(
            f"{machine}: update-prefetch failed; `journalctl -u update-prefetch` shows why"
        )
    main = _main_output(machine)[1]
    staged = _resolve(target, STAGED)
    same = "latest main build" if staged == main else f"main is {main}"
    print(f"{machine}: staged {staged}, {same}")


@task
def preflight(_: Context) -> None:
    """Fetch origin and check every machine's vars, since a deploy runs all their generators."""
    _local(["git", "fetch", "--quiet", "origin"])
    _local(["clan", "vars", "check"])
    print("preflight: passed")


def _build_system(machine: str, number: int) -> str:
    for attribute in _api(f"builds/{number}")["attributes"]:
        name = str(attribute["attr"])
        if name.startswith("checks.") and name.endswith(f".nixos-{machine}"):
            path = attribute.get("outputs", {}).get("out")
            if attribute.get("status") in ("succeeded", "skipped_local") and path:
                return str(path)
    _fail(f"nixbot build {number} has no system for {machine}")


def _refuse_behind_main(pr: int, head: str) -> None:
    _local(["git", "fetch", "--quiet", "origin", "main", head])
    behind = subprocess.run(
        ["git", "merge-base", "--is-ancestor", "origin/main", head],
        cwd=ROOT,
        check=False,
    ).returncode
    if behind != 0:
        _fail(
            f"PR #{pr} does not contain main's head, so its build would drop what main "
            f"has since; rebase it onto main and wait for CI"
        )


def _pr_build(machine: str, pr: int) -> Build:
    head = _output(
        [
            "gh",
            "pr",
            "view",
            str(pr),
            "--repo",
            GITHUB_REPO,
            "--json",
            "headRefOid,state",
            "-q",
            '.headRefOid + " " + .state',
        ]
    ).split()
    if len(head) != 2 or head[1] != "OPEN":
        _fail(f"PR #{pr} is not open")
    _refuse_behind_main(pr, head[0])
    green = [
        build
        for build in _api(f"builds?pr_number={pr}&status=succeeded")["items"]
        if build.get("pr_number") == pr
    ]
    if not green:
        _fail(f"PR #{pr} has no green nixbot build")
    latest = max(green, key=lambda build: int(build["number"]))
    if latest["commit_sha"] != head[0]:
        _fail(
            f"PR #{pr}'s latest green build is for {latest['commit_sha'][:10]}, "
            f"its head is {head[0][:10]}; wait for CI"
        )
    number = int(latest["number"])
    return Build(number, head[0], _build_system(machine, number), pr)


def _realise(machine: str, target: Remote, system: str) -> None:
    code = _stream(
        machine,
        target,
        ["nix-store", "--option", "narinfo-cache-negative-ttl", "0", "-r", system],
    )
    if code != 0:
        _fail(f"{machine}: cannot fetch {system} from the cache")


@task
def dry_activate(_: Context, machine: str, pr: int = 0) -> None:
    """Show what switching to the staged system, or to --pr's build, would restart and change."""
    setup_logging(logging.INFO)
    target = _nixos(machine, "changed")
    if pr:
        system = _pr_build(machine, pr).path
        _realise(machine, target, system)
    else:
        staged = _resolve(target, STAGED)
        if staged is None:
            _fail(f"{machine}: nothing is staged; run `inv prefetch {machine}`")
        system = staged
    for name, cmd in (
        ("dry-activate", [f"{system}/bin/switch-to-configuration", "dry-activate"]),
        ("diff-closures", ["nix", "store", "diff-closures", RUNNING, system]),
    ):
        if _stream(machine, target, cmd) != 0:
            _fail(f"{machine}: {name} against {system} failed")


SUMMARY = """m: let c = m.config; in {
  system = (m.extendModules { modules = [ ({ lib, ... }: { nix.registry = lib.mkForce { }; }) ]; }).config.system.build.toplevel.drvPath;
  units = builtins.mapAttrs (_: v: "${v.unit}") c.systemd.units;
  tcp = c.networking.firewall.allowedTCPPorts;
  udp = c.networking.firewall.allowedUDPPorts;
  interfaces = builtins.mapAttrs (_: i: { tcp = i.allowedTCPPorts; udp = i.allowedUDPPorts; }) c.networking.firewall.interfaces;
  rules = builtins.filter (l: builtins.isString l && l != "") (builtins.split "\\n" c.networking.firewall.extraInputRules);
  forward = builtins.filter (l: builtins.isString l && l != "") (builtins.split "\\n" c.networking.firewall.extraForwardRules);
  tables = builtins.mapAttrs (_: t: builtins.hashString "sha256" t.content) c.networking.nftables.tables;
  vhosts = builtins.attrNames c.services.nginx.virtualHosts;
  names = builtins.concatLists (builtins.attrValues (builtins.mapAttrs (n: v: [ n ] ++ v.extraDomainNames) c.security.acme.certs));
  state = builtins.concatLists (builtins.attrValues (builtins.mapAttrs (_: s: s.folders) c.clan.core.state));
  containers = builtins.mapAttrs (_: k: "${k.path}") c.containers;
  oci = builtins.mapAttrs (_: k: k.image) c.virtualisation.oci-containers.containers;
}"""


def _public_answer(name: str) -> str:
    if name != "mulatta.io" and not name.endswith(".mulatta.io"):
        return "not a public name"
    try:
        out = subprocess.run(
            ["dig", "+short", name, "@1.1.1.1"],
            check=False,
            capture_output=True,
            text=True,
            timeout=15,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        return f"LOOKUP FAILED: {error}"
    if out.returncode != 0:
        return f"LOOKUP FAILED: {out.stderr.strip()}"
    return " ".join(out.stdout.split()) or "NO ANSWER"


@task
def impact(_: Context, machine: str, base: str = "") -> None:
    """Show what the working tree changes on a machine against a base revision, by evaluation only."""
    rev = base or _output(["git", "merge-base", "HEAD", "origin/main"]).strip()
    rev = _output(["git", "rev-parse", "--verify", f"{rev}^{{commit}}"]).strip()
    attr = f"nixosConfigurations.{machine}"
    before = _eval(f"git+file://{ROOT}?rev={rev}#{attr}", SUMMARY)
    after = _eval(f"{ROOT}#{attr}", SUMMARY)
    print(f"{machine} against {rev[:10]}")
    if before["system"] == after["system"]:
        print("  system unchanged; this change does not touch it")
        return
    for title, lines in impact_sections(before, after):
        print(f"  {title}:")
        for line in lines:
            shown = (
                f"{line} -> {_public_answer(line)}"
                if title == "certificate names added"
                else line
            )
            print(f"    {shown}")


def _expect(machine: str, target: Remote, expect: str) -> None:
    running = _resolve(target, RUNNING)
    if running != expect:
        _fail(
            f"{machine} runs {running}, not {expect}; read `inv state {machine}` again"
        )


def _refuse_pr_vars(pr: int) -> None:
    paths = _output(
        [
            "gh",
            "pr",
            "view",
            str(pr),
            "--repo",
            GITHUB_REPO,
            "--json",
            "files",
            "-q",
            ".files[].path",
        ]
    ).split()
    diff = _output(["gh", "pr", "diff", str(pr), "--repo", GITHUB_REPO])
    if touches_vars(paths, diff):
        _fail(
            f"PR #{pr} changes vars; deploy it from main after merge, where clan uploads them"
        )


def _keep_vars(machine: str, tree: Path, head: str) -> None:
    after = _output(["git", "rev-parse", "HEAD"], cwd=tree).strip()
    if after == head:
        return
    branch = f"deploy-vars-{machine}-{datetime.now(UTC):%Y%m%d%H%M}"
    _local(["git", "branch", branch, after])
    print(
        f"{machine}: the deploy committed new vars on branch {branch}; open a pull request for it"
    )


def _deploy_main(machine: str) -> str:
    _local(["git", "fetch", "--quiet", "origin"])
    head = _output(["git", "rev-parse", "origin/main"]).strip()
    number = _green_main_build(head)
    built = _build_system(machine, number)
    with tempfile.TemporaryDirectory(prefix="deploy-") as tmp:
        tree = Path(tmp) / "dots"
        _local(["git", "worktree", "add", "--quiet", "--detach", str(tree), head])
        try:
            _local(["clan", "machines", "update", machine, "--flake", str(tree)])
        finally:
            _keep_vars(machine, tree, head)
            _local(["git", "worktree", "remove", "--force", str(tree)])
    return built


@task
def deploy(_: Context, machine: str, expect: str, pr: int = 0) -> None:
    """Switch a machine to main's green head, or to --pr's green build, if it still runs --expect."""
    setup_logging(logging.INFO)
    target = _nixos(machine, "deployed")
    _expect(machine, target, expect)
    back = f"`inv rollback {machine}` returns to {expect}"
    if pr:
        _refuse_pr_vars(pr)
        system = _pr_build(machine, pr).path
        _realise(machine, target, system)
        if _stream(machine, target, ["nix-env", "-p", PROFILE, "--set", system]) != 0:
            _fail(f"{machine}: cannot set the system profile; nothing was switched")
        _activate(machine, target, system)
    else:
        system = _deploy_main(machine)
        running = _running_after_switch(target)
        if running != system:
            print(
                f"{machine}: clan built {running}, CI built {system}; the evaluation is impure"
            )
            system = running or system
    _report_switch(machine, target, system, back)


@task
def generations(_: Context, machine: str, diff: int = 0) -> None:
    """List a machine's system generations, or show what switching to --diff changes."""
    setup_logging(logging.INFO)
    target = _nixos(machine, "listed")
    listed = _generations(machine, target)
    if not diff:
        for g in listed:
            mark = "\tcurrent" if g.current else ""
            print(f"{g.number}\t{g.created}\t{g.kernel}{mark}")
        return
    chosen = rollback_target(listed, diff)
    link = f"{PROFILE}-{chosen.number}-link"
    if _stream(machine, target, ["nix", "store", "diff-closures", RUNNING, link]):
        _fail(f"{machine}: diff-closures against generation {chosen.number} failed")


@task
def rollback(_: Context, machine: str, to: int = 0) -> None:
    """Switch a machine to an earlier system generation, the one before the current by default."""
    setup_logging(logging.INFO)
    target = _nixos(machine, "rolled back")
    listed = _generations(machine, target)
    current = next(g for g in listed if g.current)
    chosen = rollback_target(listed, to)
    system = _resolve(target, f"{PROFILE}-{chosen.number}-link")
    if system is None:
        _fail(f"{machine}: generation {chosen.number} has no system link")
    _stream(machine, target, ["nix", "store", "diff-closures", RUNNING, system])
    switched = ["nix-env", "-p", PROFILE, "--switch-generation", str(chosen.number)]
    if _stream(machine, target, switched) != 0:
        _fail(
            f"{machine}: cannot switch the profile to {chosen.number}; nothing was switched"
        )
    _activate(machine, target, system)
    _report_switch(
        machine,
        target,
        system,
        f"`inv rollback {machine} --to {current.number}` returns",
    )


CA_VARS = ROOT / "vars/per-machine/cask"
ROOT_CERT = CA_VARS / "step-ca/ca.crt/value"
INTERMEDIATE_CERT = CA_VARS / "step-intermediate-cert/intermediate.crt/value"
DURE_INTERMEDIATE = Path("modules/ca/intermediate-ca.crt")


def _x509(path: Path, *fields: str) -> str:
    return _output(["openssl", "x509", "-in", str(path), "-noout", *fields]).strip()


@task
def renew_intermediate(_: Context, dure: str = "~/git/dure") -> None:
    """Re-sign the dure intermediate with the root key and copy it into a dure checkout."""
    checkout = Path(dure).expanduser()
    published = checkout / DURE_INTERMEDIATE
    if not published.is_file():
        _fail(f"{checkout} is not a dure checkout")
    if _output(["git", "status", "--porcelain"], cwd=checkout).strip():
        _fail(f"{checkout} has uncommitted changes")
    if published.read_text().strip() != INTERMEDIATE_CERT.read_text().strip():
        _fail(f"{published} differs from cask's intermediate; publish that one first")
    key = _x509(INTERMEDIATE_CERT, "-pubkey")
    expiry = _x509(INTERMEDIATE_CERT, "-enddate")
    _local(
        [
            "clan",
            "vars",
            "generate",
            "cask",
            "--generator",
            "step-intermediate-cert",
            "--regenerate",
        ]
    )
    if _x509(INTERMEDIATE_CERT, "-pubkey") != key:
        _fail(
            "the new intermediate has another key, so issued certificates would not chain"
        )
    _output(["openssl", "verify", "-CAfile", str(ROOT_CERT), str(INTERMEDIATE_CERT)])
    shutil.copyfile(INTERMEDIATE_CERT, published)
    print(f"intermediate {expiry} -> {_x509(INTERMEDIATE_CERT, '-enddate')}")
    print(f"next: open a dure pull request with {published}, merge it,")
    print(
        "then `nix flake update dure` here, open a pull request, and deploy cask first"
    )
