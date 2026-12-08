import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from fakes import KEY, OTHER_KEY, FakeRbw, run_entry


class WrapperTest(unittest.TestCase):
    def setUp(self) -> None:
        self.dir = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.store_dir = self.dir / "store"
        self.store_dir.mkdir()
        self.rbw = FakeRbw(self.dir)

    def store(self, key: str, profile: str = "rbw") -> None:
        (self.store_dir / profile).write_text(key)

    def stored(self) -> str | None:
        path = self.store_dir / "rbw"
        return path.read_text() if path.exists() else None

    def wrap(self, *args: str, **kwargs) -> subprocess.CompletedProcess[str]:
        kwargs.setdefault("real_rbw", self.rbw.path)
        return run_entry("wrapper", args, store_dir=self.store_dir, **kwargs)

    def pty(self) -> int:
        primary, secondary = os.openpty()
        self.addCleanup(os.close, primary)
        self.addCleanup(os.close, secondary)
        return secondary

    def wrap_in_terminal(self, *args: str) -> subprocess.CompletedProcess[str]:
        terminal = self.pty()
        return self.wrap(
            *args, stdin=terminal, stderr=terminal, controlling_terminal=True
        )

    def test_locked_vault_gets_the_stored_key(self) -> None:
        self.store(KEY)
        self.wrap("get", "mail")
        call = self.rbw.last_call()
        self.assertEqual(call["argv"], ["get", "mail"])
        self.assertEqual(call["env"]["RBW_SESSION"], KEY)

    def test_named_profile_reads_its_own_key(self) -> None:
        self.store(KEY)
        self.store(OTHER_KEY, profile="rbw-work")
        self.wrap("get", "mail", env={"RBW_PROFILE": "work"})
        self.assertEqual(self.rbw.last_call()["env"]["RBW_SESSION"], OTHER_KEY)

    def test_unlocked_vault_gets_no_key(self) -> None:
        self.rbw.set_status("unlocked")
        self.store(KEY)
        self.wrap("get", "mail")
        self.assertIsNone(self.rbw.last_call()["env"]["RBW_SESSION"])

    def test_locked_vault_without_a_stored_key_runs_rbw_unchanged(self) -> None:
        self.wrap("get", "mail")
        call = self.rbw.last_call()
        self.assertEqual(call["argv"], ["get", "mail"])
        self.assertIsNone(call["env"]["RBW_SESSION"])

    def test_state_questions_leave_a_locked_vault_locked(self) -> None:
        self.store(KEY)
        for args in (
            [],
            ["unlocked"],
            ["status"],
            ["profiles"],
            ["stop-agent"],
            ["config", "show"],
            ["gen-completions", "zsh"],
            ["--version"],
            ["lock", "--help"],
            ["help", "get"],
        ):
            with self.subTest(args=args):
                self.rbw.set_status("locked")
                (self.store_dir / "loads").unlink(missing_ok=True)
                before = len(self.rbw.calls())
                self.wrap(*args, store="file-recording-loads")
                calls = self.rbw.calls()[before:]
                self.assertEqual([call["argv"] for call in calls], [args])
                self.assertIsNone(calls[0]["env"]["RBW_SESSION"])
                self.assertFalse((self.store_dir / "loads").exists())
                self.assertEqual(self.stored(), KEY)

    def test_unlocked_reports_a_locked_vault_with_a_stored_key(self) -> None:
        self.store(KEY)
        self.assertEqual(self.wrap("unlocked").returncode, 1)

    def test_session_from_the_caller_is_kept(self) -> None:
        self.store(KEY)
        self.wrap("get", "mail", env={"RBW_SESSION": OTHER_KEY})
        self.assertEqual(self.rbw.last_call()["env"]["RBW_SESSION"], OTHER_KEY)
        self.assertEqual(len(self.rbw.calls()), 1)

    def test_output_and_exit_code_are_rbw_own(self) -> None:
        self.rbw.set_status("unlocked")
        result = self.wrap("status", "--json")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, '{"status": "unlocked", "profile": null}\n')

    def test_caller_without_a_controlling_terminal_is_noninteractive(self) -> None:
        for name, stdin, stderr in (
            ("pipes", subprocess.DEVNULL, subprocess.PIPE),
            ("pty on stdin", self.pty(), subprocess.PIPE),
            ("pty on stderr", subprocess.DEVNULL, self.pty()),
        ):
            with self.subTest(name):
                self.wrap("get", "mail", stdin=stdin, stderr=stderr)
                env = self.rbw.last_call()["env"]
                self.assertEqual(env["RBW_NONINTERACTIVE"], "1")
                self.assertIsNone(env["RBW_TTY"])

    def test_terminal_stdin_keeps_rbw_interactive(self) -> None:
        self.wrap_in_terminal("get", "mail")
        env = self.rbw.last_call()["env"]
        self.assertIsNone(env["RBW_NONINTERACTIVE"])
        self.assertIsNone(env["RBW_TTY"])

    def test_terminal_with_piped_stdin_stays_interactive_on_its_tty(self) -> None:
        terminal = self.pty()
        name = os.ttyname(terminal)
        self.wrap("get", "mail", stderr=terminal, controlling_terminal=True)
        env = self.rbw.last_call()["env"]
        self.assertIsNone(env["RBW_NONINTERACTIVE"])
        self.assertEqual(env["RBW_TTY"], name)

    def test_tty_from_the_caller_is_kept(self) -> None:
        self.wrap(
            "get",
            "mail",
            stderr=self.pty(),
            controlling_terminal=True,
            env={"RBW_TTY": "/dev/caller"},
        )
        self.assertEqual(self.rbw.last_call()["env"]["RBW_TTY"], "/dev/caller")

    def test_terminal_unlocked_by_the_stored_key_stays_interactive(self) -> None:
        self.store(KEY)
        self.wrap_in_terminal("get", "mail")
        call = self.rbw.last_call()
        self.assertEqual(call["env"]["RBW_SESSION"], KEY)
        self.assertIsNone(call["env"]["RBW_NONINTERACTIVE"])

    def test_rbw_runs_with_the_platform_temp_dir(self) -> None:
        shell_tmpdir = str(self.dir / "shell-tmp")
        self.rbw.set_status("unlocked")
        self.wrap("get", "mail", env={"TMPDIR": shell_tmpdir}, native_env=True)
        seen = {call["env"]["TMPDIR"] for call in self.rbw.calls()}
        self.assertEqual(seen, {expected_tmpdir(shell_tmpdir)})

    def test_locking_forgets_the_stored_key(self) -> None:
        self.store(KEY)
        self.wrap("lock")
        self.wrap("get", "mail")
        self.assertIn(["lock"], [call["argv"] for call in self.rbw.calls()])
        self.assertIsNone(self.rbw.last_call()["env"]["RBW_SESSION"])

    def test_purging_forgets_the_stored_key(self) -> None:
        self.store(KEY)
        self.wrap("purge")
        self.wrap("get", "mail")
        self.assertIsNone(self.rbw.last_call()["env"]["RBW_SESSION"])

    def test_help_for_lock_or_purge_keeps_the_stored_key(self) -> None:
        self.store(KEY)
        for args in (
            ["lock", "--help"],
            ["lock", "-h"],
            ["purge", "--help"],
            ["--version", "lock"],
        ):
            with self.subTest(args=args):
                self.wrap(*args)
                self.assertEqual(self.rbw.last_call()["argv"], args)
                self.assertEqual(self.stored(), KEY)

    def test_locking_with_an_unreachable_store_still_locks(self) -> None:
        result = self.wrap("lock", store="keychain-without-tool")
        self.assertEqual(self.rbw.last_call()["argv"], ["lock"])
        self.assertEqual(len(result.stderr.splitlines()), 1)

    def test_locking_with_a_broken_credential_directory_still_locks(self) -> None:
        (self.store_dir / "file").write_text("")
        result = self.wrap("lock", store="systemd-creds-in-a-file")
        self.assertEqual(self.rbw.last_call()["argv"], ["lock"])
        self.assertEqual(len(result.stderr.splitlines()), 1)

    def test_unreachable_store_still_runs_rbw(self) -> None:
        (self.store_dir / "rbw.cred").write_text("sealed")
        result = self.wrap("get", "mail", store="systemd-creds-without-tool")
        call = self.rbw.last_call()
        self.assertEqual(call["argv"], ["get", "mail"])
        self.assertIsNone(call["env"]["RBW_SESSION"])
        self.assertEqual(len(result.stderr.splitlines()), 1)

    def test_dead_stored_key_is_forgotten_and_rbw_runs_without_it(self) -> None:
        self.store(KEY)
        self.rbw.fail_unlock("session_invalid")
        self.wrap("get", "mail")
        call = self.rbw.last_call()
        self.assertEqual(call["argv"], ["get", "mail"])
        self.assertIsNone(call["env"]["RBW_SESSION"])
        self.assertIsNone(self.stored())

    def test_dead_key_in_a_store_that_cannot_delete_still_runs_rbw(self) -> None:
        self.store(KEY)
        self.rbw.fail_unlock("session_invalid")
        result = self.wrap("get", "mail", store="file-undeletable")
        call = self.rbw.last_call()
        self.assertEqual(call["argv"], ["get", "mail"])
        self.assertIsNone(call["env"]["RBW_SESSION"])
        self.assertEqual(len(result.stderr.splitlines()), 1)

    def test_other_unlock_failure_keeps_the_key_for_rbw_to_report(self) -> None:
        self.store(KEY)
        self.rbw.fail_unlock("network")
        self.wrap("get", "mail")
        call = self.rbw.last_call()
        self.assertEqual(call["argv"], ["get", "mail"])
        self.assertEqual(call["env"]["RBW_SESSION"], KEY)
        self.assertEqual(self.stored(), KEY)

    def test_live_stored_key_is_kept(self) -> None:
        self.store(KEY)
        self.wrap("get", "mail")
        self.assertEqual(self.rbw.last_call()["env"]["RBW_SESSION"], KEY)
        self.assertEqual(self.stored(), KEY)

    def test_error_format_reaches_rbw_only_from_the_caller(self) -> None:
        self.store(KEY)
        self.wrap("get", "mail")
        self.assertIsNone(self.rbw.last_call()["env"]["RBW_ERROR_FORMAT"])
        self.rbw.set_status("locked")
        self.rbw.fail_unlock("session_invalid")
        self.wrap("get", "mail", env={"RBW_ERROR_FORMAT": "text"})
        self.assertIsNone(self.stored())
        self.assertEqual(self.rbw.last_call()["env"]["RBW_ERROR_FORMAT"], "text")

    def test_missing_real_rbw_is_a_clear_error(self) -> None:
        result = self.wrap("get", "mail", real_rbw=None)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("RBW_SESSION_REAL_RBW", result.stderr)


def expected_tmpdir(shell_tmpdir: str) -> str:
    if sys.platform != "darwin":
        return shell_tmpdir
    getconf = shutil.which("getconf") or "/usr/bin/getconf"
    return subprocess.run(
        [getconf, "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True, check=True
    ).stdout.strip()


if __name__ == "__main__":
    unittest.main()
