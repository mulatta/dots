import os
import subprocess
import sys
from collections.abc import Generator, Mapping
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

from rbw_session.model import (
    Profile,
    RbwSessionError,
    SessionKey,
    parse_session_key,
)

SERVICE = "rbw-session"
KEYCHAIN_NOT_FOUND = 44
# _CS_DARWIN_USER_TEMP_DIR from <unistd.h>; os.confstr_names lacks it.
CS_DARWIN_USER_TEMP_DIR = 65537


class StoreError(RbwSessionError):
    pass


class UnsupportedPlatform(RbwSessionError):
    pass


class CredentialStore(Protocol):
    def put(self, profile: Profile, key: SessionKey) -> None: ...

    def load(self, profile: Profile) -> SessionKey | None: ...

    def delete(self, profile: Profile) -> None: ...

    def has(self, profile: Profile) -> bool: ...


@contextmanager
def filesystem_errors() -> Generator[None]:
    try:
        yield
    except OSError as e:
        raise StoreError(f"{e.filename}: {e.strerror}") from e


def run_tool(
    argv: list[str], *, input: str | None = None, ok: tuple[int, ...] = (0,)
) -> subprocess.CompletedProcess[str]:
    try:
        result = subprocess.run(
            argv, input=input, capture_output=True, text=True, check=False
        )
    except OSError as e:
        raise StoreError(f"{Path(argv[0]).name} {argv[1]}: {e.strerror}") from e
    if result.returncode not in ok:
        detail = result.stderr.strip() or f"exit {result.returncode}"
        raise StoreError(f"{Path(argv[0]).name} {argv[1]}: {detail}")
    return result


def keychain_quote(arg: str) -> str:
    escaped = arg.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


@dataclass(frozen=True)
class KeychainStore:
    security: str = "/usr/bin/security"

    def item(self, profile: Profile) -> list[str]:
        return ["-s", SERVICE, "-a", profile]

    def put(self, profile: Profile, key: SessionKey) -> None:
        command = ["add-generic-password", "-U", *self.item(profile), "-w", key.value]
        line = " ".join(keychain_quote(arg) for arg in command)
        run_tool([self.security, "-i"], input=f"{line}\n")

    def load(self, profile: Profile) -> SessionKey | None:
        result = run_tool(
            [self.security, "find-generic-password", *self.item(profile), "-w"],
            ok=(0, KEYCHAIN_NOT_FOUND),
        )
        if result.returncode == KEYCHAIN_NOT_FOUND:
            return None
        return parse_session_key(result.stdout)

    def delete(self, profile: Profile) -> None:
        run_tool(
            [self.security, "delete-generic-password", *self.item(profile)],
            ok=(0, KEYCHAIN_NOT_FOUND),
        )

    def has(self, profile: Profile) -> bool:
        result = run_tool(
            [self.security, "find-generic-password", *self.item(profile)],
            ok=(0, KEYCHAIN_NOT_FOUND),
        )
        return result.returncode == 0


@dataclass(frozen=True)
class SystemdCredsStore:
    directory: Path
    systemd_creds: str = "systemd-creds"

    def path(self, profile: Profile) -> Path:
        return self.directory / f"{profile}.cred"

    def put(self, profile: Profile, key: SessionKey) -> None:
        with filesystem_errors():
            self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
            self.directory.chmod(0o700)
        target = self.path(profile)
        staging = target.with_name(f"{target.name}.new")
        run_tool(
            [
                self.systemd_creds,
                "encrypt",
                "--user",
                f"--name={SERVICE}",
                "-",
                str(staging),
            ],
            input=key.value,
        )
        with filesystem_errors():
            staging.replace(target)

    def load(self, profile: Profile) -> SessionKey | None:
        source = self.path(profile)
        if not self.has(profile):
            return None
        result = run_tool(
            [
                self.systemd_creds,
                "decrypt",
                "--user",
                f"--name={SERVICE}",
                str(source),
                "-",
            ]
        )
        return parse_session_key(result.stdout)

    def delete(self, profile: Profile) -> None:
        with filesystem_errors():
            self.path(profile).unlink(missing_ok=True)

    def has(self, profile: Profile) -> bool:
        with filesystem_errors():
            try:
                self.path(profile).stat()
            except FileNotFoundError:
                return False
        return True


@dataclass(frozen=True)
class Platform:
    store: CredentialStore
    rbw_env: Mapping[str, str]


def current_platform(env: Mapping[str, str] = os.environ) -> Platform:
    match sys.platform:
        case "darwin":
            tmpdir = os.confstr(CS_DARWIN_USER_TEMP_DIR)
            if tmpdir is None:
                raise UnsupportedPlatform("macOS has no per-user temp directory")
            return Platform(KeychainStore(), {"TMPDIR": tmpdir})
        case "linux":
            config_home = env.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
            return Platform(SystemdCredsStore(Path(config_home) / SERVICE), {})
        case other:
            raise UnsupportedPlatform(f"rbw-session does not support {other}")
