import base64
import binascii
import json
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from enum import Enum
from typing import NewType

Profile = NewType("Profile", str)

SESSION_KEY_BYTES = 64
REAL_RBW_VAR = "RBW_SESSION_REAL_RBW"


class RbwSessionError(Exception):
    pass


class InvalidProfile(RbwSessionError):
    pass


class InvalidSessionKey(RbwSessionError):
    pass


class InvalidStatus(RbwSessionError):
    pass


class MissingRealRbw(RbwSessionError):
    pass


def profile_from_env(env: Mapping[str, str]) -> Profile:
    name = env.get("RBW_PROFILE", "")
    if not name:
        return Profile("rbw")
    if "/" in name:
        raise InvalidProfile("RBW_PROFILE can't contain '/'")
    return Profile(f"rbw-{name}")


class SessionUse(Enum):
    REPORTS_STATE = "reports_state"
    ENDS_SESSION = "ends_session"
    NEEDS_SESSION = "needs_session"


STATE_COMMANDS = frozenset(
    {
        "unlocked",
        "status",
        "profiles",
        "stop-agent",
        "config",
        "help",
        "gen-completions",
    }
)
SESSION_ENDING_COMMANDS = frozenset({"lock", "purge"})
PRINT_ONLY_FLAGS = frozenset({"-h", "--help", "-V", "--version"})


def session_use(args: Sequence[str]) -> SessionUse:
    command = next((arg for arg in args if not arg.startswith("-")), None)
    if (
        command is None
        or command in STATE_COMMANDS
        or not PRINT_ONLY_FLAGS.isdisjoint(args)
    ):
        return SessionUse.REPORTS_STATE
    if command in SESSION_ENDING_COMMANDS:
        return SessionUse.ENDS_SESSION
    return SessionUse.NEEDS_SESSION


def real_rbw_from_env(env: Mapping[str, str]) -> str:
    path = env.get(REAL_RBW_VAR)
    if not path:
        raise MissingRealRbw(f"{REAL_RBW_VAR} is not set to the rbw to run")
    return path


@dataclass(frozen=True, repr=False)
class SessionKey:
    value: str

    def __repr__(self) -> str:
        return "SessionKey(<redacted>)"

    __str__ = __repr__


def parse_session_key(raw: str) -> SessionKey:
    value = raw.strip()
    try:
        decoded = base64.b64decode(value, validate=True)
    except binascii.Error as e:
        raise InvalidSessionKey("session key is not base64") from e
    if len(decoded) != SESSION_KEY_BYTES:
        raise InvalidSessionKey(
            f"session key has {len(decoded)} bytes, not {SESSION_KEY_BYTES}"
        )
    return SessionKey(value)


class VaultStatus(Enum):
    UNLOCKED = "unlocked"
    LOCKED = "locked"
    UNAUTHENTICATED = "unauthenticated"


class RbwErrorCode(Enum):
    SESSION_INVALID = "session_invalid"
    OTHER = "other"


def parse_error_code(raw: bytes) -> RbwErrorCode:
    for line in reversed(raw.splitlines()):
        try:
            payload = json.loads(line)
        except ValueError:
            continue
        if isinstance(payload, dict) and "code" in payload:
            try:
                return RbwErrorCode(payload["code"])
            except ValueError:
                return RbwErrorCode.OTHER
    return RbwErrorCode.OTHER


def parse_status(raw: bytes) -> VaultStatus:
    try:
        payload = json.loads(raw)
        return VaultStatus(payload["status"])
    except (ValueError, TypeError, KeyError) as e:
        raise InvalidStatus(f"unexpected rbw status: {raw[:200]!r}") from e
