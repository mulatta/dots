import os
import stat
import tempfile
import unittest
from pathlib import Path

from fakes import FAKE_SECURITY, FAKE_SYSTEMD_CREDS, KEY, OTHER_KEY, FakeTool
from rbw_session.model import Profile, SessionKey
from rbw_session.platform import (
    CredentialStore,
    KeychainStore,
    StoreError,
    SystemdCredsStore,
)

PROFILE = Profile("rbw")


class Contract:
    class Store(unittest.TestCase):
        tool: FakeTool
        store: CredentialStore

        def test_nothing_is_stored_at_first(self) -> None:
            self.assertIsNone(self.store.load(PROFILE))
            self.assertFalse(self.store.has(PROFILE))

        def test_load_returns_what_put_stored(self) -> None:
            self.store.put(PROFILE, SessionKey(KEY))
            self.assertEqual(self.store.load(PROFILE), SessionKey(KEY))
            self.assertTrue(self.store.has(PROFILE))

        def test_put_again_replaces_the_key(self) -> None:
            self.store.put(PROFILE, SessionKey(KEY))
            self.store.put(PROFILE, SessionKey(OTHER_KEY))
            self.assertEqual(self.store.load(PROFILE), SessionKey(OTHER_KEY))

        def test_profiles_are_kept_apart(self) -> None:
            self.store.put(Profile("rbw-work"), SessionKey(KEY))
            self.assertIsNone(self.store.load(PROFILE))

        def test_delete_removes_the_key_and_can_run_twice(self) -> None:
            self.store.put(PROFILE, SessionKey(KEY))
            self.store.delete(PROFILE)
            self.store.delete(PROFILE)
            self.assertIsNone(self.store.load(PROFILE))
            self.assertFalse(self.store.has(PROFILE))

        def test_key_never_appears_in_a_command_line(self) -> None:
            self.store.put(PROFILE, SessionKey(KEY))
            self.store.load(PROFILE)
            self.store.has(PROFILE)
            self.store.delete(PROFILE)
            log = self.tool.argv_log()
            self.assertNotEqual(log, "")
            self.assertNotIn(KEY, log)


class KeychainStoreTest(Contract.Store):
    def setUp(self) -> None:
        directory = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.tool = FakeTool(directory, "security", FAKE_SECURITY)
        self.store = KeychainStore(security=str(self.tool.path))

    def test_has_does_not_ask_for_the_secret(self) -> None:
        self.store.put(PROFILE, SessionKey(KEY))
        before = self.tool.argv_log()
        self.assertTrue(self.store.has(PROFILE))
        added = self.tool.argv_log()[len(before) :]
        self.assertIn("find-generic-password", added)
        self.assertNotIn('"-w"', added)


class SystemdCredsStoreTest(Contract.Store):
    def setUp(self) -> None:
        directory = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.tool = FakeTool(directory, "systemd-creds", FAKE_SYSTEMD_CREDS)
        self.directory = directory / "config" / "rbw-session"
        self.missing = directory / "missing-tool"
        self.store = SystemdCredsStore(
            self.directory, systemd_creds=str(self.tool.path)
        )

    def test_missing_tool_is_a_store_error(self) -> None:
        store = SystemdCredsStore(self.directory, systemd_creds=str(self.missing))
        self.store.put(PROFILE, SessionKey(KEY))
        with self.assertRaises(StoreError):
            store.load(PROFILE)

    def test_credential_directory_that_is_a_file_is_a_store_error(self) -> None:
        self.directory.parent.mkdir(parents=True)
        self.directory.write_text("")
        with self.assertRaises(StoreError):
            self.store.put(PROFILE, SessionKey(KEY))
        with self.assertRaises(StoreError):
            self.store.delete(PROFILE)

    @unittest.skipIf(os.geteuid() == 0, "root reads any directory")
    def test_unreadable_credential_directory_is_a_store_error(self) -> None:
        self.store.put(PROFILE, SessionKey(KEY))
        self.directory.chmod(0)
        self.addCleanup(self.directory.chmod, 0o700)
        for call in (self.store.load, self.store.has, self.store.delete):
            with self.subTest(call=call.__name__), self.assertRaises(StoreError):
                call(PROFILE)

    def test_credential_directory_is_private_to_the_user(self) -> None:
        self.store.put(PROFILE, SessionKey(KEY))
        mode = stat.S_IMODE(os.stat(self.directory).st_mode)
        self.assertEqual(mode, 0o700)
        self.assertTrue((self.directory / "rbw.cred").exists())


if __name__ == "__main__":
    unittest.main()
