import subprocess
import tempfile
import unittest
from pathlib import Path

from fakes import KEY, OTHER_KEY, FakeRbw, run_entry
from test_wrapper import expected_tmpdir


class CliTest(unittest.TestCase):
    def setUp(self) -> None:
        self.dir = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.store_dir = self.dir / "store"
        self.store_dir.mkdir()
        self.rbw = FakeRbw(self.dir)

    def stored(self) -> str | None:
        path = self.store_dir / "rbw"
        return path.read_text() if path.exists() else None

    def cli(self, *args: str, **kwargs) -> subprocess.CompletedProcess[str]:
        return run_entry(
            "cli", args, store_dir=self.store_dir, real_rbw=self.rbw.path, **kwargs
        )

    def assert_key_not_shown(self, result: subprocess.CompletedProcess[str]) -> None:
        self.assertNotIn(KEY, result.stdout)
        self.assertNotIn(KEY, result.stderr)

    def test_init_stores_the_session_from_the_master_password(self) -> None:
        result = self.cli("init", input="hunter2\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.rbw.password().rstrip("\n"), "hunter2")
        self.assertEqual(self.stored(), KEY)
        self.assertNotEqual(result.stdout, "")
        self.assert_key_not_shown(result)

    def test_init_logs_in_first_when_unauthenticated(self) -> None:
        self.rbw.set_status("unauthenticated")
        result = self.cli("init", input="hunter2\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        commands = [call["argv"][0] for call in self.rbw.calls()]
        self.assertLess(commands.index("login"), commands.index("unlock"))
        self.assertEqual(self.stored(), KEY)

    def test_init_does_not_log_in_when_already_authenticated(self) -> None:
        self.rbw.set_status("unlocked")
        self.cli("init", input="hunter2\n")
        commands = [call["argv"][0] for call in self.rbw.calls()]
        self.assertNotIn("login", commands)

    def test_init_with_a_wrong_password_stores_nothing(self) -> None:
        self.rbw.reject_password()
        result = self.cli("init", input="wrong\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIsNone(self.stored())

    def test_init_again_replaces_the_stored_key(self) -> None:
        self.cli("init", input="hunter2\n")
        (self.rbw.state / "session").write_text(OTHER_KEY)
        result = self.cli("init", input="hunter2\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.stored(), OTHER_KEY)

    def test_lock_locks_the_vault_and_deletes_the_key(self) -> None:
        self.rbw.set_status("unlocked")
        (self.store_dir / "rbw").write_text(KEY)
        result = self.cli("lock")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["lock"], [call["argv"] for call in self.rbw.calls()])
        self.assertIsNone(self.stored())

    def test_lock_with_nothing_stored_succeeds(self) -> None:
        self.assertEqual(self.cli("lock").returncode, 0)

    def test_status_without_a_key_points_to_init(self) -> None:
        result = self.cli("status")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("locked", result.stdout)
        self.assertIn("rbw-session init", result.stdout)

    def test_status_with_a_key_needs_nothing(self) -> None:
        (self.store_dir / "rbw").write_text(KEY)
        result = self.cli("status")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("rbw-session init", result.stdout)
        self.assert_key_not_shown(result)

    def test_status_when_logged_out_points_to_init_even_with_a_key(self) -> None:
        self.rbw.set_status("unauthenticated")
        (self.store_dir / "rbw").write_text(KEY)
        result = self.cli("status")
        self.assertIn("rbw-session init", result.stdout)

    def test_rbw_runs_with_the_platform_temp_dir(self) -> None:
        shell_tmpdir = str(self.dir / "shell-tmp")
        self.cli(
            "init", input="hunter2\n", env={"TMPDIR": shell_tmpdir}, native_env=True
        )
        seen = {call["env"]["TMPDIR"] for call in self.rbw.calls()}
        self.assertEqual(seen, {expected_tmpdir(shell_tmpdir)})

    def test_unknown_subcommand_fails(self) -> None:
        self.assertNotEqual(self.cli("unlock").returncode, 0)


if __name__ == "__main__":
    unittest.main()
