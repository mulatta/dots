import base64
import json
import unittest

from fakes import KEY
from rbw_session.model import (
    InvalidProfile,
    InvalidSessionKey,
    InvalidStatus,
    RbwErrorCode,
    VaultStatus,
    parse_error_code,
    parse_session_key,
    parse_status,
    profile_from_env,
)


class ProfileTest(unittest.TestCase):
    def test_unset_or_empty_profile_is_the_default_folder(self) -> None:
        self.assertEqual(profile_from_env({}), "rbw")
        self.assertEqual(profile_from_env({"RBW_PROFILE": ""}), "rbw")

    def test_named_profile_gets_the_rbw_prefix(self) -> None:
        self.assertEqual(profile_from_env({"RBW_PROFILE": "work"}), "rbw-work")

    def test_profile_with_a_slash_is_rejected(self) -> None:
        with self.assertRaises(InvalidProfile):
            profile_from_env({"RBW_PROFILE": "../work"})


class SessionKeyTest(unittest.TestCase):
    def test_key_of_64_bytes_is_accepted_without_surrounding_whitespace(self) -> None:
        self.assertEqual(parse_session_key(f"{KEY}\n").value, KEY)

    def test_wrong_length_or_not_base64_is_rejected(self) -> None:
        short = base64.b64encode(bytes(63)).decode()
        long = base64.b64encode(bytes(65)).decode()
        for raw in (short, long, "", "not base64!", KEY[:-4]):
            with self.subTest(raw=raw), self.assertRaises(InvalidSessionKey):
                parse_session_key(raw)

    def test_key_value_never_shows_in_repr_or_str(self) -> None:
        key = parse_session_key(KEY)
        self.assertNotIn(KEY, repr(key))
        self.assertNotIn(KEY, str(key))
        self.assertNotIn(KEY, f"{key} {[key]}")


class StatusTest(unittest.TestCase):
    def test_each_rbw_status_parses(self) -> None:
        for raw, status in (
            ("unlocked", VaultStatus.UNLOCKED),
            ("locked", VaultStatus.LOCKED),
            ("unauthenticated", VaultStatus.UNAUTHENTICATED),
        ):
            with self.subTest(raw=raw):
                payload = json.dumps({"status": raw, "profile": None}).encode()
                self.assertIs(parse_status(payload), status)

    def test_unknown_or_malformed_status_is_rejected(self) -> None:
        for raw in (b"", b"locked", b"[]", b'{"status": "open"}', b"{}"):
            with self.subTest(raw=raw), self.assertRaises(InvalidStatus):
                parse_status(raw)


class ErrorCodeTest(unittest.TestCase):
    def test_invalid_session_parses(self) -> None:
        raw = b'{"code":"session_invalid","message":"the session key is invalid"}\n'
        self.assertIs(parse_error_code(raw), RbwErrorCode.SESSION_INVALID)

    def test_error_line_parses_among_log_lines_and_blank_lines(self) -> None:
        error = b'{"code":"session_invalid","message":"the session key is invalid"}'
        warn = b"[WARN  rbw] could not activate the agent service"
        for raw in (
            warn + b"\n" + error + b"\n",
            error + b"\n\n  \n",
            b"\xff\xfe log line\n" + error + b"\n",
            error + b"\n" + warn + b"\n",
        ):
            with self.subTest(raw=raw):
                self.assertIs(parse_error_code(raw), RbwErrorCode.SESSION_INVALID)

    def test_other_codes_and_malformed_errors_are_other(self) -> None:
        for raw in (
            b'{"code":"locked","message":"the vault is locked"}',
            b'{"code":"two_step_required","methods":[0],"message":"two-step"}',
            b'{"code":"other","message":"failed"}',
            b'{"message":"the session key is invalid"}',
            b'{"code":["session_invalid"]}',
            b'["session_invalid"]',
            b"rbw unlock: the session key is invalid",
            b"[WARN  rbw] could not activate the agent service\nrbw unlock: failed\n",
            b'{"code":"session_invalid"}\n{"code":"locked","message":"locked"}\n',
            b"",
            b'{"code":"session_invalid","message":"\xff"}',
        ):
            with self.subTest(raw=raw):
                self.assertIs(parse_error_code(raw), RbwErrorCode.OTHER)


if __name__ == "__main__":
    unittest.main()
