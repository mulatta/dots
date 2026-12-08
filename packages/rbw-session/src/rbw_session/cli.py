import argparse
import getpass
import os
import subprocess
import sys
from collections.abc import Mapping, Sequence

from rbw_session.model import (
    Profile,
    RbwSessionError,
    VaultStatus,
    parse_session_key,
    parse_status,
    profile_from_env,
    real_rbw_from_env,
)
from rbw_session.platform import Platform, current_platform
from rbw_session.wrapper import plan_rbw_env


class Rbw:
    def __init__(self, path: str, env: Mapping[str, str]) -> None:
        self.path = path
        self.env = dict(env)

    def run(
        self,
        *args: str,
        check: bool = False,
        input: str | None = None,
        capture: bool = False,
    ) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [self.path, *args],
            check=check,
            env=self.env,
            input=input,
            stdout=subprocess.PIPE if capture else None,
            text=True,
        )

    def status(self) -> VaultStatus:
        result = self.run("status", "--json", check=True, capture=True)
        return parse_status(result.stdout.encode())


def init(rbw: Rbw, platform: Platform, profile: Profile) -> int:
    if rbw.status() is VaultStatus.UNAUTHENTICATED:
        rbw.run("login", check=True)
    password = getpass.getpass("Master password: ")
    result = rbw.run(
        "unlock",
        "--password-stdin",
        "--session",
        input=f"{password}\n",
        capture=True,
    )
    if result.returncode != 0:
        return result.returncode
    lines = result.stdout.splitlines()
    key = parse_session_key(lines[-1] if lines else "")
    platform.store.put(profile, key)
    print(f"Stored a session key for {profile}; rbw unlocks with it from now on.")
    return 0


def lock(rbw: Rbw, platform: Platform, profile: Profile) -> int:
    result = rbw.run("lock")
    platform.store.delete(profile)
    print(f"Removed the session key for {profile}.")
    return result.returncode


def status(rbw: Rbw, platform: Platform, profile: Profile) -> int:
    vault = rbw.status()
    stored = platform.store.has(profile)
    ready = stored and vault is not VaultStatus.UNAUTHENTICATED
    print(f"profile: {profile}")
    print(f"vault: {vault.value}")
    print(f"stored session key: {'yes' if stored else 'no'}")
    print(f"next step: {'none' if ready else 'run rbw-session init'}")
    return 0


COMMANDS = {"init": init, "lock": lock, "status": status}


def main(argv: Sequence[str] | None = None, platform: Platform | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="rbw-session",
        description="Keep an rbw session key so a locked vault unlocks without "
        "the master password.",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("init", help="log in if needed and store a new session key")
    commands.add_parser("lock", help="lock the vault and delete the stored key")
    commands.add_parser("status", help="show the vault state and the stored key")
    args = parser.parse_args(argv)
    try:
        platform = platform or current_platform()
        env = plan_rbw_env(os.environ, platform, interactive=True, pinentry_tty=None)
        rbw = Rbw(real_rbw_from_env(env), env)
        return COMMANDS[args.command](rbw, platform, profile_from_env(env))
    except RbwSessionError as e:
        print(f"rbw-session: {e}", file=sys.stderr)
        return 1
    except subprocess.CalledProcessError as e:
        return e.returncode or 1
