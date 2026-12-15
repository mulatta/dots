import argparse
import json
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

PLACEHOLDER_HASH = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
SEPARATELY_UPDATED_INPUTS = {"nixpkgs"}


@dataclass
class Package:
    name: str
    method: str
    path: Path
    extra_args: list[str] | None = None


def get_flake_root() -> Path:
    result = run_cmd(["git", "rev-parse", "--show-toplevel"], check=False)
    if result.returncode != 0:
        sys.exit("Error: not inside a git repository")
    return Path(result.stdout.strip())


def run_cmd(
    cmd: list[str], cwd: Path | None = None, check: bool = True
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, check=check)


def git_has_changes(flake_root: Path) -> bool:
    result = run_cmd(["git", "status", "--porcelain"], cwd=flake_root, check=False)
    return bool(result.stdout.strip())


def get_current_version(pkg: Package) -> str | None:
    srcs_file = pkg.path / "srcs.json"
    if srcs_file.exists():
        try:
            data = json.loads(srcs_file.read_text())
            return data.get("version")
        except json.JSONDecodeError:
            pass

    nix_file = pkg.path / "default.nix"
    if nix_file.exists():
        import re

        match = re.search(r'version = "([^"]+)";', nix_file.read_text())
        if match:
            return match.group(1)

    return None


def discover_packages(pkgs_dir: Path) -> list[Package]:
    packages: list[Package] = []

    for pkg_dir in pkgs_dir.iterdir():
        if not pkg_dir.is_dir():
            continue

        nix_update_args_file = pkg_dir / "nix-update-args"
        if nix_update_args_file.exists():
            args = nix_update_args_file.read_text().strip().split()
            packages.append(
                Package(
                    name=pkg_dir.name,
                    method="nix-update",
                    path=pkg_dir,
                    extra_args=args,
                )
            )
            continue

        update_script = pkg_dir / "update.py"
        if update_script.exists():
            packages.append(
                Package(
                    name=pkg_dir.name,
                    method="custom",
                    path=pkg_dir,
                )
            )

    return sorted(packages, key=lambda p: p.name)


def run_nix_update(pkg: Package, flake_root: Path, dry_run: bool = False) -> bool:
    cmd = [
        "nix-update",
        "--flake",
        f"packages.x86_64-linux.{pkg.name}",
    ]

    if pkg.extra_args:
        cmd.extend(pkg.extra_args)

    print(f"  Running: {' '.join(cmd)}")

    if dry_run:
        print("  (dry-run, skipping)")
        return True

    result = subprocess.run(
        cmd, check=False, cwd=flake_root, capture_output=True, text=True
    )

    if result.returncode != 0:
        print(f"  Error: {result.stderr}")
        return False

    if result.stdout:
        print(f"  {result.stdout.strip()}")

    return True


def run_custom_update(pkg: Package, dry_run: bool = False) -> bool:
    update_script = pkg.path / "update.py"

    print(f"  Running: {update_script}")

    if dry_run:
        print("  (dry-run, skipping)")
        return True

    result = subprocess.run([sys.executable, str(update_script)], check=False)
    if result.returncode != 0:
        print(f"  Error: update.py exited with code {result.returncode}")
        return False
    return True


def fix_placeholder_hash(pkg: Package, flake_root: Path) -> bool:
    target_file = None
    for filename in ("default.nix", "srcs.json"):
        filepath = pkg.path / filename
        if filepath.exists() and PLACEHOLDER_HASH in filepath.read_text():
            target_file = filepath
            break

    if target_file is None:
        return True

    print(f"  Fixing npmDepsHash in {target_file.name}...")

    result = run_cmd(
        ["nix", "build", f".#packages.x86_64-linux.{pkg.name}", "--no-link"],
        cwd=flake_root,
        check=False,
    )

    match = re.search(r"got:\s+(sha256-\S+)", result.stderr)
    if not match:
        print("  Error: could not extract hash from nix build output")
        if result.stderr:
            print(f"  {result.stderr[:500]}")
        return False

    correct_hash = match.group(1)
    print(f"  Got hash: {correct_hash}")

    content = target_file.read_text()
    target_file.write_text(content.replace(PLACEHOLDER_HASH, correct_hash))
    return True


def update_package(pkg: Package, flake_root: Path, dry_run: bool = False) -> bool:
    print(f"\nUpdating {pkg.name} (method: {pkg.method})...")

    if pkg.method == "nix-update":
        return run_nix_update(pkg, flake_root, dry_run)
    elif pkg.method == "custom":
        if not run_custom_update(pkg, dry_run):
            return False
        if not dry_run:
            return fix_placeholder_hash(pkg, flake_root)
        return True
    else:
        print(f"  Error: Unknown method: {pkg.method}")
        return False


def create_pr_for_package(
    pkg: Package, flake_root: Path, dry_run: bool = False
) -> bool:
    branch_name = f"update/{pkg.name}"

    print(f"\nCreating PR for {pkg.name}...")

    check_branch = run_cmd(
        ["git", "ls-remote", "--heads", "origin", branch_name],
        cwd=flake_root,
        check=False,
    )
    if check_branch.stdout.strip():
        print(f"  Branch {branch_name} already exists on remote, skipping")
        return True

    if dry_run:
        print("  (dry-run, skipping)")
        return True

    return _create_pr_in_worktree(pkg, flake_root, branch_name)


def _create_pr_in_worktree(pkg: Package, flake_root: Path, branch_name: str) -> bool:
    with tempfile.TemporaryDirectory() as tmpdir:
        worktree_path = Path(tmpdir) / "worktree"

        result = run_cmd(
            ["git", "worktree", "add", "-b", branch_name, str(worktree_path)],
            cwd=flake_root,
            check=False,
        )
        if result.returncode != 0:
            print(f"  Error creating worktree: {result.stderr}")
            return False

        try:
            return _run_update_and_create_pr(
                pkg, flake_root, worktree_path, branch_name
            )
        finally:
            run_cmd(
                ["git", "worktree", "remove", "--force", str(worktree_path)],
                cwd=flake_root,
                check=False,
            )
            run_cmd(["git", "branch", "-D", branch_name], cwd=flake_root, check=False)


def _run_update_and_create_pr(
    pkg: Package, flake_root: Path, worktree_path: Path, branch_name: str
) -> bool:
    old_version = get_current_version(pkg)

    worktree_pkg = Package(
        name=pkg.name,
        method=pkg.method,
        path=worktree_path / "packages" / pkg.name,
        extra_args=pkg.extra_args,
    )

    if pkg.method == "nix-update":
        success = run_nix_update(worktree_pkg, worktree_path, dry_run=False)
    elif pkg.method == "custom":
        success = run_custom_update(worktree_pkg, dry_run=False)
        if success:
            success = fix_placeholder_hash(worktree_pkg, worktree_path)
    else:
        success = False

    if not success:
        print("  Update failed")
        return False

    if not git_has_changes(worktree_path):
        print("  No changes, already up to date")
        return True

    new_version = get_current_version(worktree_pkg)
    old_ver = old_version or "unknown"
    new_ver = new_version or "unknown"

    run_cmd(["git", "add", "-A"], cwd=worktree_path)
    commit_msg = f"{pkg.name}: {old_ver} -> {new_ver}"

    for key, val in [
        ("user.name", "github-actions[bot]"),
        ("user.email", "41898282+github-actions[bot]@users.noreply.github.com"),
    ]:
        check = run_cmd(["git", "config", key], cwd=worktree_path, check=False)
        if check.returncode != 0:
            run_cmd(["git", "config", key, val], cwd=worktree_path)

    run_cmd(["git", "commit", "-m", commit_msg], cwd=worktree_path)

    push_result = run_cmd(
        ["git", "push", "-u", "origin", branch_name], cwd=worktree_path, check=False
    )
    if push_result.returncode != 0:
        print(f"  Error pushing: {push_result.stderr}")
        return False

    pr_body = f"Automated update of {pkg.name} from {old_ver} to {new_ver}."
    pr_result = run_cmd(
        [
            "gh",
            "pr",
            "create",
            "--title",
            commit_msg,
            "--body",
            pr_body,
            "--label",
            "dependencies",
        ],
        cwd=worktree_path,
        check=False,
    )

    if pr_result.returncode != 0:
        print(f"  Error creating PR: {pr_result.stderr}")
        return False

    print(f"  Created PR: {pr_result.stdout.strip()}")
    return True


def updatable_inputs(lock: dict) -> list[str]:
    root = lock["nodes"]["root"]["inputs"]
    return sorted(
        name
        for name, node in root.items()
        if isinstance(node, str) and name not in SEPARATELY_UPDATED_INPUTS
    )


def describe_input_change(old: dict, new: dict, name: str) -> tuple[str, str]:
    def locked(lock: dict) -> dict:
        return lock["nodes"][lock["nodes"]["root"]["inputs"][name]]["locked"]

    before, after = locked(old), locked(new)
    old_rev, new_rev = before.get("rev", "?"), after.get("rev", "?")
    body = f"Move `{name}` from `{old_rev[:12]}` to `{new_rev[:12]}`."
    if after.get("type") == "github":
        compare = f"https://github.com/{after['owner']}/{after['repo']}/compare/{old_rev}...{new_rev}"
        body += f" Changes: {compare}"
    return f"flake: update {name}", body


def create_pr_for_input(name: str, flake_root: Path, dry_run: bool = False) -> bool:
    branch = f"update-input/{name}"
    print(f"\n{name}:")
    with tempfile.TemporaryDirectory() as tmpdir:
        worktree = Path(tmpdir) / "worktree"
        added = run_cmd(
            ["git", "worktree", "add", "--detach", str(worktree), "HEAD"],
            cwd=flake_root,
            check=False,
        )
        if added.returncode != 0:
            print(f"  Error creating worktree: {added.stderr}")
            return False
        try:
            old = json.loads((worktree / "flake.lock").read_text())
            updated = run_cmd(
                ["nix", "flake", "update", name], cwd=worktree, check=False
            )
            if updated.returncode != 0:
                print(f"  Error updating: {updated.stderr.strip()}")
                return False
            new = json.loads((worktree / "flake.lock").read_text())
            if old == new:
                print("  up to date")
                return True
            title, body = describe_input_change(old, new, name)
            print(f"  {body}")
            if dry_run:
                return True
            run_cmd(["git", "commit", "-m", title, "flake.lock"], cwd=worktree)
            pushed = run_cmd(
                ["git", "push", "-f", "origin", f"HEAD:refs/heads/{branch}"],
                cwd=worktree,
                check=False,
            )
            if pushed.returncode != 0:
                print(f"  Error pushing: {pushed.stderr}")
                return False
            open_prs = run_cmd(
                [
                    "gh",
                    "pr",
                    "list",
                    "--head",
                    branch,
                    "--state",
                    "open",
                    "--json",
                    "number",
                    "--jq",
                    "length",
                ],
                cwd=worktree,
            ).stdout.strip()
            if open_prs != "0":
                edited = run_cmd(
                    ["gh", "pr", "edit", branch, "--body", body],
                    cwd=worktree,
                    check=False,
                )
                if edited.returncode != 0:
                    print(f"  Error updating PR: {edited.stderr}")
                    return False
                print("  refreshed the open pull request")
                return True
            created = run_cmd(
                [
                    "gh",
                    "pr",
                    "create",
                    "--head",
                    branch,
                    "--title",
                    title,
                    "--body",
                    body,
                    "--label",
                    "dependencies",
                ],
                cwd=worktree,
                check=False,
            )
            if created.returncode != 0:
                print(f"  Error creating PR: {created.stderr}")
                return False
            print(f"  Created PR: {created.stdout.strip()}")
            return True
        finally:
            run_cmd(
                ["git", "worktree", "remove", "--force", str(worktree)],
                cwd=flake_root,
                check=False,
            )


def update_inputs(flake_root: Path, dry_run: bool) -> int:
    lock = json.loads((flake_root / "flake.lock").read_text())
    results = [
        create_pr_for_input(name, flake_root, dry_run)
        for name in updatable_inputs(lock)
    ]
    print(f"\n{'=' * 40}")
    print(f"Results: {results.count(True)} succeeded, {results.count(False)} failed")
    return 0 if all(results) else 1


def list_packages(packages: list[Package]) -> None:
    print("Packages with nix-update:")
    for pkg in packages:
        if pkg.method == "nix-update":
            args = " ".join(pkg.extra_args or [])
            print(f"  - {pkg.name}" + (f" ({args})" if args else ""))

    print("\nPackages with custom update.py:")
    for pkg in packages:
        if pkg.method == "custom":
            print(f"  - {pkg.name}")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Update third-party packages in ./packages"
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would be done without making changes",
    )
    parser.add_argument(
        "--package",
        "-p",
        help="Update only the specified package",
    )
    parser.add_argument(
        "--list",
        "-l",
        action="store_true",
        help="List all discovered packages",
    )
    parser.add_argument(
        "--pr",
        action="store_true",
        help="Create a PR for each updated package (uses git worktrees)",
    )
    parser.add_argument(
        "--inputs",
        action="store_true",
        help="Update each flake input except nixpkgs, one PR per input",
    )

    args = parser.parse_args()

    flake_root = get_flake_root()
    if args.inputs:
        return update_inputs(flake_root, args.dry_run)
    pkgs_dir = flake_root / "packages"

    packages = discover_packages(pkgs_dir)

    if args.list:
        list_packages(packages)
        return 0

    if args.package:
        packages = [p for p in packages if p.name == args.package]
        if not packages:
            print(f"Error: Package '{args.package}' not found")
            return 1

    success_count = 0
    failure_count = 0

    for pkg in packages:
        if args.pr:
            if create_pr_for_package(pkg, flake_root, args.dry_run):
                success_count += 1
            else:
                failure_count += 1
        else:
            if update_package(pkg, flake_root, args.dry_run):
                success_count += 1
            else:
                failure_count += 1

    print(f"\n{'=' * 40}")
    print(f"Results: {success_count} succeeded, {failure_count} failed")

    return 0 if failure_count == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
