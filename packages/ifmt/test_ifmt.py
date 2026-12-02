import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("ifmt.py")
NO_FORMATTER = 3

FAKE_IETS = """\
import json, os, sys
with open(os.environ["FAKE_LOG"], "a") as f:
    f.write(json.dumps({"argv": ["iets", *sys.argv[1:]], "cwd": os.getcwd(),
                        "git_dir": os.environ.get("GIT_DIR")}) + "\\n")
mode = os.environ["FAKE_IETS"]
print("warning: setting 'plugin-files' is ignored", file=sys.stderr)
if mode == "nofmt":
    attribute = sys.argv[-1].removeprefix(".#")
    print(f"error: flake 'x' does not provide attribute '{attribute}'", file=sys.stderr)
    sys.exit(1)
if mode == "fail":
    print("error: iets cannot evaluate this", file=sys.stderr)
    sys.exit(1)
if mode == "unsupported":
    print("error: import from derivation is not supported", file=sys.stderr)
    sys.exit(3)
if sys.argv[1] == "eval":
    print(os.environ["FAKE_EVAL_OUT"], end="")
    sys.exit(0)
if mode == "buildfail":
    print("error: builder for 'fmt.drv' failed", file=sys.stderr)
    sys.exit(100)
link = sys.argv[3]
if os.path.lexists(link):
    os.unlink(link)
os.symlink(os.environ["FAKE_FORMATTER"], link)
print("/nix/store/fake-treefmt")
"""

FAKE_TOOL = """\
import json, os, sys
with open(os.environ["FAKE_LOG"], "a") as f:
    f.write(json.dumps({"argv": [os.path.basename(sys.argv[0]), *sys.argv[1:]],
                        "cwd": os.getcwd(), "git_dir": os.environ.get("GIT_DIR"),
                        "exe": sys.argv[0]}) + "\\n")
"""


def system() -> str:
    u = os.uname()
    machine = {"arm64": "aarch64"}.get(u.machine, u.machine)
    return f"{machine}-{u.sysname.lower()}"


class IfmtTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        self.log = self.tmp / "log"
        self.cache = self.tmp / "cache"
        self.root = self.tmp / "repo"
        (self.root / ".git").mkdir(parents=True)
        (self.root / "flake.nix").write_text("{ }\n")
        (self.root / "sub").mkdir()
        self.formatter = self.formatter_dir("formatter", "treefmt")
        self.eval_out = self.formatter
        self.extra_env: dict[str, str] = {}
        self.tool(self.bin / "nix", FAKE_TOOL)

    def formatter_dir(self, name: str, *programs: str) -> Path:
        d = self.tmp / name
        (d / "bin").mkdir(parents=True)
        for p in programs:
            self.tool(d / "bin" / p, FAKE_TOOL)
        return d

    def tool(self, path: Path, body: str) -> None:
        path.write_text(f"#!{sys.executable}\n{body}")
        path.chmod(0o755)

    def run_ifmt(
        self, *args: str, iets: str | None = "ok", cwd: Path | None = None
    ) -> subprocess.CompletedProcess[str]:
        if iets is not None:
            self.tool(self.bin / "iets", FAKE_IETS)
        env = {
            "PATH": str(self.bin),
            "XDG_CACHE_HOME": str(self.cache),
            "FAKE_LOG": str(self.log),
            "FAKE_IETS": iets or "",
            "FAKE_FORMATTER": str(self.formatter),
            "FAKE_EVAL_OUT": str(self.eval_out),
            **self.extra_env,
        }
        return subprocess.run(
            [sys.executable, "-I", "-S", str(SCRIPT), *args],
            cwd=cwd or self.root / "sub",
            env=env,
            check=False,
            capture_output=True,
            text=True,
        )

    def tearDown(self) -> None:
        cache = self.cache / "ifmt"
        left = (
            [p.name for p in cache.iterdir() if not p.is_symlink()]
            if cache.exists()
            else []
        )
        self.assertEqual(left, [])

    def calls(self) -> list[dict]:
        if not self.log.exists():
            return []
        calls = [json.loads(line) for line in self.log.read_text().splitlines()]
        self.log.unlink()
        return calls

    def commands(self) -> list[list[str]]:
        return [c["argv"][:2] for c in self.calls()]

    def test_first_run_builds_the_formatter_from_the_flake_root(self) -> None:
        result = self.run_ifmt("--", "a.nix", "b.py")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "")
        evaluate, build, formatter = self.calls()
        ref = f".#formatter.{system()}"
        self.assertEqual(evaluate["argv"], ["iets", "eval", "--raw", ref + ".outPath"])
        self.assertEqual(build["argv"][:3], ["iets", "build", "-o"])
        self.assertTrue(build["argv"][3].startswith(str(self.cache / "ifmt") + "/"))
        self.assertEqual(build["argv"][4], ref)
        self.assertEqual(evaluate["cwd"], str(self.root))
        self.assertEqual(build["cwd"], str(self.root))
        self.assertEqual(formatter["argv"], ["treefmt", "a.nix", "b.py"])
        self.assertEqual(formatter["cwd"], str(self.root / "sub"))

    def test_skips_the_build_when_the_link_holds_the_evaluated_path(self) -> None:
        self.run_ifmt("a.nix")
        self.calls()

        result = self.run_ifmt("a.nix")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.commands(), [["iets", "eval"], ["treefmt", "a.nix"]])

    def test_points_the_link_at_a_new_path_that_is_in_the_store(self) -> None:
        self.run_ifmt("a.nix")
        self.calls()
        self.eval_out = self.formatter_dir("formatter2", "treefmt")

        result = self.run_ifmt("a.nix")

        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls()
        self.assertEqual([c["argv"][:2] for c in calls][:1], [["iets", "eval"]])
        self.assertEqual(len(calls), 2)
        self.assertTrue(calls[1]["exe"].startswith(str(self.cache / "ifmt")))
        link = Path(calls[1]["exe"]).parent.parent
        self.assertEqual(os.readlink(link), str(self.eval_out))

    def test_builds_when_the_evaluated_path_is_not_in_the_store(self) -> None:
        self.run_ifmt("a.nix")
        self.calls()
        self.eval_out = self.tmp / "missing"

        result = self.run_ifmt("a.nix")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.commands(),
            [["iets", "eval"], ["iets", "build"], ["treefmt", "a.nix"]],
        )

    def test_runs_the_first_program_when_there_is_no_treefmt(self) -> None:
        self.formatter = self.eval_out = self.formatter_dir("plain", "zzz", "nixfmt")

        result = self.run_ifmt("a.nix")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.commands()[-1], ["nixfmt", "a.nix"])

    def test_each_flake_root_gets_its_own_link(self) -> None:
        other = self.tmp / "other"
        (other / ".git").mkdir(parents=True)
        (other / "flake.nix").write_text("{ }\n")

        self.run_ifmt("a.nix")
        self.run_ifmt("a.nix", cwd=other)

        links = [c["argv"][3] for c in self.calls() if c["argv"][1] == "build"]
        self.assertEqual(len(set(links)), 2)

    def test_keeps_git_variables_from_iets_but_not_from_the_formatter(self) -> None:
        self.extra_env = {"GIT_DIR": str(self.root / ".git"), "GIT_INDEX_FILE": "x"}

        result = self.run_ifmt("a.nix")

        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls()
        self.assertEqual([c["git_dir"] for c in calls[:-1]], [None, None])
        self.assertEqual(calls[-1]["git_dir"], str(self.root / ".git"))

    def test_falls_back_to_nix_fmt_without_iets(self) -> None:
        result = self.run_ifmt("--", "a.nix", iets=None)

        self.assertEqual(result.returncode, 0, result.stderr)
        (call,) = self.calls()
        self.assertEqual(call["argv"], ["nix", "fmt", "--", "a.nix"])
        self.assertEqual(call["cwd"], str(self.root / "sub"))

    def test_falls_back_to_nix_fmt_when_iets_fails(self) -> None:
        for mode in ("fail", "unsupported"):
            with self.subTest(mode):
                result = self.run_ifmt("a.nix", iets=mode)

                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("error:", result.stderr)
                self.assertEqual(self.commands()[-1], ["nix", "fmt"])

    def test_reports_a_failed_build_without_falling_back(self) -> None:
        result = self.run_ifmt("a.nix", iets="buildfail")

        self.assertEqual(result.returncode, 100)
        self.assertIn("builder for 'fmt.drv' failed", result.stderr)
        self.assertEqual(self.commands(), [["iets", "eval"], ["iets", "build"]])

    def test_if_present_skips_missing_formatter_or_flake(self) -> None:
        result = self.run_ifmt("--if-present", iets="nofmt")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.commands(), [["iets", "eval"]])

        (self.root / "flake.nix").unlink()
        result = self.run_ifmt("--if-present")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls(), [])

    def test_if_present_propagates_formatter_failure(self) -> None:
        self.tool(self.formatter / "bin/treefmt", FAKE_TOOL + "sys.exit(3)")
        result = self.run_ifmt("--if-present", "--", "a.nix")
        self.assertEqual(result.returncode, 3)
        self.assertEqual(self.commands()[-1], ["treefmt", "a.nix"])

    def test_reports_a_flake_without_formatter(self) -> None:
        result = self.run_ifmt("a.nix", iets="nofmt")

        self.assertEqual(result.returncode, NO_FORMATTER)
        self.assertIn("no formatter", result.stderr)
        self.assertEqual(self.commands(), [["iets", "eval"]])

    def test_stops_at_the_repository_root_without_flake(self) -> None:
        (self.root / "flake.nix").unlink()
        (self.tmp / "flake.nix").write_text("{ }\n")

        result = self.run_ifmt("a.nix")

        self.assertEqual(result.returncode, 1)
        self.assertIn("no flake.nix", result.stderr)
        self.assertEqual(self.calls(), [])


if __name__ == "__main__":
    unittest.main()
