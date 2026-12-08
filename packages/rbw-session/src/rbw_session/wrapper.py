import os
import subprocess
import sys
from collections.abc import Mapping, Sequence
from typing import NoReturn

from rbw_session.model import (
    RbwErrorCode,
    RbwSessionError,
    SessionKey,
    SessionUse,
    parse_error_code,
    profile_from_env,
    real_rbw_from_env,
    session_use,
)
from rbw_session.platform import Platform, current_platform


def plan_rbw_env(
    env: Mapping[str, str], platform: Platform, interactive: bool
) -> dict[str, str]:
    planned = {**env, **platform.rbw_env}
    if not interactive:
        planned["RBW_NONINTERACTIVE"] = "1"
    return planned


def main(
    argv: Sequence[str] | None = None, platform: Platform | None = None
) -> NoReturn:
    args = sys.argv[1:] if argv is None else list(argv)
    try:
        real = real_rbw_from_env(os.environ)
    except RbwSessionError as e:
        sys.exit(f"rbw: {e}")
    platform = platform or current_platform()
    env = plan_rbw_env(os.environ, platform, sys.stdin.isatty())
    use = session_use(args)
    if use is SessionUse.ENDS_SESSION:
        forget_key(platform, env)
    elif (
        use is SessionUse.NEEDS_SESSION
        and "RBW_SESSION" not in env
        and not is_unlocked(real, env)
    ):
        try:
            key = platform.store.load(profile_from_env(env))
        except RbwSessionError as e:
            print(f"rbw: no stored session key: {e}", file=sys.stderr)
            key = None
        if key is not None:
            if unlock_error(real, env, key) is RbwErrorCode.SESSION_INVALID:
                forget_key(platform, env)
            else:
                env["RBW_SESSION"] = key.value
    os.execve(real, [real, *args], env)


def forget_key(platform: Platform, env: Mapping[str, str]) -> None:
    try:
        platform.store.delete(profile_from_env(env))
    except RbwSessionError as e:
        print(f"rbw: could not delete the stored session key: {e}", file=sys.stderr)


def unlock_error(
    real: str, env: Mapping[str, str], key: SessionKey
) -> RbwErrorCode | None:
    result = subprocess.run(
        [real, "unlock"],
        check=False,
        env={
            **env,
            "RBW_SESSION": key.value,
            "RBW_NONINTERACTIVE": "1",
            "RBW_ERROR_FORMAT": "json",
        },
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
    )
    return None if result.returncode == 0 else parse_error_code(result.stderr)


def is_unlocked(real: str, env: Mapping[str, str]) -> bool:
    result = subprocess.run(
        [real, "unlocked"],
        check=False,
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return result.returncode == 0
