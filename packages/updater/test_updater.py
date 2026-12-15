import importlib.util
import json
import subprocess
from pathlib import Path
from unittest.mock import Mock, patch

import pytest

from updater.__main__ import (
    PLACEHOLDER_HASH,
    Package,
    create_pr_for_package,
    fix_placeholder_hash,
    run_custom_update,
    run_nix_update,
)


@pytest.fixture
def pkg_dir(tmp_path: Path) -> Path:
    d = tmp_path / "packages" / "test-pkg"
    d.mkdir(parents=True)
    return d


def make_package(pkg_dir: Path) -> Package:
    return Package(name="test-pkg", method="custom", path=pkg_dir)


class TestFixPlaceholderHash:
    def test_replaces_placeholder_in_srcs_json(self, pkg_dir: Path, tmp_path: Path):
        srcs = {
            "version": "0-unstable-2026-01-01",
            "rev": "abc123",
            "srcHash": "sha256-real",
            "npmDepsHash": PLACEHOLDER_HASH,
        }
        (pkg_dir / "srcs.json").write_text(json.dumps(srcs))

        correct_hash = "sha256-RealCorrectHashFromNixBuild000000000000000="
        fake_stderr = f"error: hash mismatch\n  got: {correct_hash}\n"
        fake_result = subprocess.CompletedProcess([], 1, stdout="", stderr=fake_stderr)

        pkg = make_package(pkg_dir)
        with patch("updater.__main__.run_cmd", return_value=fake_result):
            assert fix_placeholder_hash(pkg, tmp_path) is True

        result = json.loads((pkg_dir / "srcs.json").read_text())
        assert result["npmDepsHash"] == correct_hash

    def test_skips_when_no_placeholder(self, pkg_dir: Path, tmp_path: Path):
        existing_hash = "sha256-ExistingOldHash00000000000000000000000000="
        srcs = {
            "version": "0-unstable-2026-01-01",
            "rev": "abc123",
            "srcHash": "sha256-real",
            "npmDepsHash": existing_hash,
        }
        (pkg_dir / "srcs.json").write_text(json.dumps(srcs))

        pkg = make_package(pkg_dir)
        with patch("updater.__main__.run_cmd") as mock_cmd:
            assert fix_placeholder_hash(pkg, tmp_path) is True
            mock_cmd.assert_not_called()

        result = json.loads((pkg_dir / "srcs.json").read_text())
        assert result["npmDepsHash"] == existing_hash


def load_radicle_update_module():
    update_script = (
        Path(__file__).resolve().parents[1] / "radicle-desktop" / "update.py"
    )
    spec = importlib.util.spec_from_file_location(
        "test_radicle_desktop_update", update_script
    )
    assert spec is not None
    assert spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class TestRadicleDesktopUpdatePy:
    def test_writes_version_url_hash_without_npm_placeholder(
        self, tmp_path: Path, monkeypatch
    ):
        srcs_file = tmp_path / "srcs.json"
        srcs_file.write_text(
            json.dumps(
                {
                    "version": "0.10.0",
                    "url": "https://example.invalid/radicle-desktop-0.10.0-aarch64.dmg",
                    "hash": "sha256-old",
                }
            )
        )

        module = load_radicle_update_module()
        module.__file__ = str(tmp_path / "update.py")
        mirror_url = "https://github.com/mulatta/dots/releases/download/radicle-desktop-mirror/radicle-desktop-0.11.0-aarch64.dmg"
        mirror_hash = "sha256-newDmgHash0000000000000000000000000000000="

        monkeypatch.setattr(
            module,
            "get_latest_version",
            lambda: {"version": "0.11.0", "sha": "b02c1556"},
            raising=False,
        )
        monkeypatch.setattr(
            module,
            "mirror_to_github",
            lambda version, sha: mirror_url,
            raising=False,
        )
        monkeypatch.setattr(
            module, "get_nix_hash", lambda url: mirror_hash, raising=False
        )
        monkeypatch.setattr(
            module,
            "get_latest_commit",
            lambda: ("b02c1556", 1779451373),
            raising=False,
        )
        monkeypatch.setattr(
            module, "nix_prefetch_git", lambda url, rev: "sha256-src", raising=False
        )

        module.main()

        result = json.loads(srcs_file.read_text())
        assert result == {"version": "0.11.0", "url": mirror_url, "hash": mirror_hash}
        assert PLACEHOLDER_HASH not in srcs_file.read_text()

    def test_skips_when_latest_version_matches_current(
        self, tmp_path: Path, monkeypatch
    ):
        srcs_file = tmp_path / "srcs.json"
        current = {
            "version": "0.11.0",
            "url": "https://example.invalid/radicle-desktop-0.11.0-aarch64.dmg",
            "hash": "sha256-current",
        }
        srcs_file.write_text(json.dumps(current, indent=2) + "\n")

        module = load_radicle_update_module()
        module.__file__ = str(tmp_path / "update.py")
        mirror_to_github = Mock()
        get_nix_hash = Mock()

        monkeypatch.setattr(
            module,
            "get_latest_version",
            lambda: {"version": "0.11.0", "sha": "b02c1556"},
            raising=False,
        )
        monkeypatch.setattr(module, "mirror_to_github", mirror_to_github, raising=False)
        monkeypatch.setattr(module, "get_nix_hash", get_nix_hash, raising=False)

        module.main()

        assert json.loads(srcs_file.read_text()) == current
        mirror_to_github.assert_not_called()
        get_nix_hash.assert_not_called()


# nix-update >= 1.14 rejects a leading .# on the attribute argument.
class TestRunNixUpdateAttrPath:
    def test_attr_has_no_flake_prefix(self, tmp_path: Path):
        pkg = Package(
            name="example-pkg", method="nix-update", path=tmp_path, extra_args=[]
        )

        ok = subprocess.CompletedProcess([], 0, stdout="", stderr="")
        with patch("updater.__main__.subprocess.run", return_value=ok) as mock_run:
            assert run_nix_update(pkg, tmp_path) is True

        cmd = mock_run.call_args.args[0]
        assert cmd[0] == "nix-update"
        assert "--flake" in cmd
        attr = cmd[cmd.index("--flake") + 1]
        assert not attr.startswith("."), (
            f"nix-update attribute must not start with '.#' (got: {attr!r}). "
            "nix-update 1.14+ rejects this with AttributePathError."
        )
        assert attr == "packages.x86_64-linux.example-pkg"


class TestCreatePrBranchExists:
    def test_existing_branch_returns_true(self, tmp_path: Path):
        pkg = Package(name="test-pkg", method="custom", path=tmp_path)

        fake_result = subprocess.CompletedProcess(
            [], 0, stdout="abc123\trefs/heads/update/test-pkg\n", stderr=""
        )
        with patch("updater.__main__.run_cmd", return_value=fake_result):
            result = create_pr_for_package(pkg, tmp_path)

        assert result is True, (
            "Skipping an already-existing branch is not a failure — "
            "the PR already exists"
        )

    def test_no_existing_branch_proceeds(self, tmp_path: Path):
        pkg = Package(name="test-pkg", method="custom", path=tmp_path)

        empty_result = subprocess.CompletedProcess([], 0, stdout="", stderr="")

        with (
            patch("updater.__main__.run_cmd", return_value=empty_result),
            patch(
                "updater.__main__._create_pr_in_worktree", return_value=True
            ) as mock_create,
        ):
            result = create_pr_for_package(pkg, tmp_path)

        assert result is True
        mock_create.assert_called_once()


class TestRunCustomUpdateArgvIsolation:
    def _write_update_py(self, pkg_dir: Path, body: str) -> None:
        (pkg_dir / "update.py").write_text(body)

    def test_argparse_child_does_not_see_parent_argv(self, pkg_dir: Path, monkeypatch):
        self._write_update_py(
            pkg_dir,
            "import argparse\n"
            "p = argparse.ArgumentParser()\n"
            "p.add_argument('--check', action='store_true')\n"
            "p.parse_args()\n",
        )
        monkeypatch.setattr("sys.argv", ["updater", "--pr"])

        assert run_custom_update(make_package(pkg_dir)) is True

    def test_child_exit_code_is_a_failure(self, pkg_dir: Path):
        self._write_update_py(pkg_dir, "raise SystemExit('boom')\n")
        assert run_custom_update(make_package(pkg_dir)) is False

    def test_child_exception_is_a_failure(self, pkg_dir: Path):
        self._write_update_py(pkg_dir, "raise RuntimeError('boom')\n")
        assert run_custom_update(make_package(pkg_dir)) is False

    def test_child_runs_as_main(self, pkg_dir: Path):
        self._write_update_py(
            pkg_dir,
            "if __name__ == '__main__':\n    raise SystemExit(3)\n",
        )
        assert run_custom_update(make_package(pkg_dir)) is False


def lock_with(nodes: dict, root_inputs: dict) -> dict:
    return {"nodes": {"root": {"inputs": root_inputs}, **nodes}}


class TestUpdatableInputs:
    def test_skips_nixpkgs_and_follows(self):
        from updater.__main__ import updatable_inputs

        lock = lock_with(
            {"srvos": {}, "nixpkgs": {}, "disko_2": {}},
            {
                "srvos": "srvos",
                "nixpkgs": "nixpkgs",
                "disko": "disko_2",
                "systems": ["srvos", "systems"],
            },
        )
        assert updatable_inputs(lock) == ["disko", "srvos"]


class TestDescribeInputChange:
    def test_github_input_links_the_compare_view(self):
        from updater.__main__ import describe_input_change

        def lock(rev: str) -> dict:
            node = {
                "locked": {"type": "github", "owner": "o", "repo": "r", "rev": rev},
                "original": {"type": "github", "owner": "o", "repo": "r"},
            }
            return lock_with({"r_node": node}, {"thing": "r_node"})

        title, body = describe_input_change(lock("a" * 40), lock("b" * 40), "thing")
        assert title == "flake: update thing"
        assert "aaaaaaaaaaaa" in body and "bbbbbbbbbbbb" in body
        assert "https://github.com/o/r/compare/" + "a" * 40 + "..." + "b" * 40 in body

    def test_other_input_names_both_revisions(self):
        from updater.__main__ import describe_input_change

        def lock(rev: str) -> dict:
            node = {
                "locked": {"type": "git", "url": "https://git.example/x", "rev": rev}
            }
            return lock_with({"x": node}, {"x": "x"})

        _, body = describe_input_change(lock("1" * 40), lock("2" * 40), "x")
        assert "111111111111" in body and "222222222222" in body
        assert "compare" not in body
