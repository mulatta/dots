import base64
import fcntl
import json
import os
import subprocess
import sys
import termios
from collections.abc import Mapping, Sequence
from pathlib import Path

from rbw_session.model import Profile, SessionKey
from rbw_session.platform import (
    CredentialStore,
    KeychainStore,
    StoreError,
    SystemdCredsStore,
)

KEY = base64.b64encode(bytes(range(64))).decode()
OTHER_KEY = base64.b64encode(bytes(range(64, 128))).decode()

FAKE_RBW = """
import json, os, sys
from pathlib import Path

state = Path(STATE)
args = sys.argv[1:]
names = ("RBW_SESSION", "RBW_NONINTERACTIVE", "RBW_ERROR_FORMAT", "RBW_TTY", "TMPDIR")
seen = {n: os.environ.get(n) for n in names}
with (state / "calls.jsonl").open("a") as log:
    log.write(json.dumps({"argv": args, "env": seen}) + "\\n")
status_file = state / "status"
status = status_file.read_text()
match args:
    case ["unlocked"]:
        sys.exit(0 if status == "unlocked" else 1)
    case ["status", "--json"]:
        print(json.dumps({"status": status, "profile": None}))
    case ["login"]:
        status_file.write_text("unlocked")
    case ["unlock", "--password-stdin", "--session"]:
        (state / "password").write_text(sys.stdin.read())
        if (state / "reject").exists():
            print("rbw unlock: invalid password", file=sys.stderr)
            sys.exit(1)
        status_file.write_text("unlocked")
        print((state / "session").read_text())
    case ["unlock"]:
        error = state / "unlock-error"
        if error.exists():
            code = error.read_text()
            if os.environ.get("RBW_ERROR_FORMAT") == "json":
                print(json.dumps({"code": code, "message": "failed"}), file=sys.stderr)
            else:
                print(f"rbw unlock: {code}", file=sys.stderr)
            sys.exit(1)
        status_file.write_text("unlocked")
    case ["lock"]:
        status_file.write_text("locked")
"""

FAKE_SECURITY = """
import json, shlex, sys
from pathlib import Path

state = Path(STATE)
items_file = state / "items.json"
with (state / "argv.jsonl").open("a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")


def run(args):
    items = json.loads(items_file.read_text()) if items_file.exists() else {}
    command, rest = args[0], args[1:]
    opts, update, show = {}, False, False
    while rest:
        flag, rest = rest[0], rest[1:]
        if flag == "-U":
            update = True
        elif flag == "-w" and command != "add-generic-password":
            show = True
        else:
            opts[flag], rest = rest[0], rest[1:]
    item = opts["-s"] + "/" + opts["-a"]
    if command == "add-generic-password":
        if item in items and not update:
            return 45
        items[item] = opts["-w"]
    elif item not in items:
        return 44
    elif command == "find-generic-password":
        print(items[item] if show else "keychain: attributes")
    elif command == "delete-generic-password":
        del items[item]
    items_file.write_text(json.dumps(items))
    return 0


if sys.argv[1:] == ["-i"]:
    code = 0
    for line in sys.stdin:
        code = run(shlex.split(line))
    sys.exit(code)
sys.exit(run(sys.argv[1:]))
"""

FAKE_SYSTEMD_CREDS = """
import base64, json, sys
from pathlib import Path

state = Path(STATE)
with (state / "argv.jsonl").open("a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
match sys.argv[1:]:
    case ["encrypt", "--user", name, "-", out]:
        data = base64.b64encode(sys.stdin.buffer.read()).decode()
        Path(out).write_text(json.dumps({"name": name, "data": data}))
    case ["decrypt", "--user", name, src, "-"]:
        blob = json.loads(Path(src).read_text())
        if blob["name"] != name:
            sys.exit(1)
        sys.stdout.buffer.write(base64.b64decode(blob["data"]))
    case _:
        sys.exit(2)
"""


def write_script(path: Path, body: str, state: Path) -> Path:
    path.write_text(f"#!{sys.executable}\nSTATE = {str(state)!r}\n{body}")
    path.chmod(0o755)
    return path


class FakeRbw:
    def __init__(self, directory: Path, status: str = "locked") -> None:
        self.state = directory / "rbw-state"
        self.state.mkdir()
        (self.state / "status").write_text(status)
        (self.state / "session").write_text(KEY)
        self.path = write_script(directory / "rbw", FAKE_RBW, self.state)

    def set_status(self, status: str) -> None:
        (self.state / "status").write_text(status)

    def fail_unlock(self, code: str) -> None:
        (self.state / "unlock-error").write_text(code)

    def reject_password(self) -> None:
        (self.state / "reject").touch()

    def password(self) -> str:
        return (self.state / "password").read_text()

    def calls(self) -> list[dict]:
        log = self.state / "calls.jsonl"
        if not log.exists():
            return []
        return [json.loads(line) for line in log.read_text().splitlines()]

    def last_call(self) -> dict:
        return self.calls()[-1]


class FakeTool:
    def __init__(self, directory: Path, name: str, body: str) -> None:
        self.state = directory / f"{name}-state"
        self.state.mkdir()
        self.path = write_script(directory / name, body, self.state)

    def argv_log(self) -> str:
        log = self.state / "argv.jsonl"
        return log.read_text() if log.exists() else ""


class FileStore:
    def __init__(self, directory: Path) -> None:
        self.directory = directory

    def put(self, profile: Profile, key: SessionKey) -> None:
        (self.directory / profile).write_text(key.value)

    def load(self, profile: Profile) -> SessionKey | None:
        path = self.directory / profile
        return SessionKey(path.read_text()) if path.exists() else None

    def delete(self, profile: Profile) -> None:
        (self.directory / profile).unlink(missing_ok=True)

    def has(self, profile: Profile) -> bool:
        return (self.directory / profile).exists()


class UndeletableFileStore(FileStore):
    def delete(self, profile: Profile) -> None:
        raise StoreError("delete failed")


class LoadRecordingFileStore(FileStore):
    def load(self, profile: Profile) -> SessionKey | None:
        with (self.directory / "loads").open("a") as log:
            log.write(f"{profile}\n")
        return super().load(profile)


def make_store(kind: str, directory: Path) -> CredentialStore:
    missing_tool = str(directory / "missing-tool")
    match kind:
        case "keychain-without-tool":
            return KeychainStore(security=missing_tool)
        case "systemd-creds-without-tool":
            return SystemdCredsStore(directory, systemd_creds=missing_tool)
        case "file-undeletable":
            return UndeletableFileStore(directory)
        case "file-recording-loads":
            return LoadRecordingFileStore(directory)
        case "systemd-creds-in-a-file":
            return SystemdCredsStore(directory / "file", systemd_creds=missing_tool)
        case _:
            return FileStore(directory)


CHILD = """
import sys
from pathlib import Path
from fakes import make_store
from rbw_session.platform import Platform, current_platform
from rbw_session import {module}

rbw_env = current_platform().rbw_env if sys.argv[3] == "native" else {{}}
platform = Platform(make_store(sys.argv[2], Path(sys.argv[1])), rbw_env)
sys.exit({module}.main(sys.argv[4:], platform=platform))
"""


def take_stderr_as_controlling_terminal() -> None:
    fcntl.ioctl(2, termios.TIOCSCTTY, 0)


def run_entry(
    module: str,
    args: Sequence[str],
    *,
    store_dir: Path,
    real_rbw: Path | None,
    store: str = "file",
    env: Mapping[str, str] | None = None,
    native_env: bool = False,
    stdin: int | None = subprocess.DEVNULL,
    input: str | None = None,
    stderr: int = subprocess.PIPE,
    controlling_terminal: bool = False,
) -> subprocess.CompletedProcess[str]:
    child_env = {
        "HOME": str(store_dir),
        "PATH": os.environ.get("PATH", ""),
        "PYTHONPATH": os.pathsep.join([str(Path(__file__).parent), *sys.path]),
        **(env or {}),
    }
    if real_rbw is not None:
        child_env["RBW_SESSION_REAL_RBW"] = str(real_rbw)
    return subprocess.run(
        [
            sys.executable,
            "-c",
            CHILD.format(module=module),
            str(store_dir),
            store,
            "native" if native_env else "none",
            *args,
        ],
        check=False,
        env=child_env,
        stdin=None if input is not None else stdin,
        input=input,
        stdout=subprocess.PIPE,
        stderr=stderr,
        text=True,
        start_new_session=True,
        preexec_fn=take_stderr_as_controlling_terminal
        if controlling_terminal
        else None,
        timeout=30,
    )
