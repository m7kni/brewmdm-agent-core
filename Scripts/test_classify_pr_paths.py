"""Unit and integration tests for Scripts/classify-pr-paths.py."""

from __future__ import annotations

import importlib.util
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT_PATH = Path(__file__).resolve().with_name("classify-pr-paths.py")


def load_classifier():
    spec = importlib.util.spec_from_file_location("classify_pr_paths", SCRIPT_PATH)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def run_git(repo: Path, *args: str) -> str:
    return subprocess.check_output(
        ["git", *args],
        cwd=repo,
        stderr=subprocess.PIPE,
        text=True,
    ).strip()


def init_repo(root: Path) -> Path:
    repo = root / "repo"
    repo.mkdir()
    run_git(repo, "init", "--initial-branch=main")
    run_git(repo, "config", "user.name", "Test User")
    run_git(repo, "config", "user.email", "test@example.com")
    return repo


def commit_files(repo: Path, files: dict[str, str], message: str) -> str:
    for rel, content in files.items():
        path = repo / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
        run_git(repo, "add", "--", rel)
    run_git(repo, "commit", "-m", message)
    return run_git(repo, "rev-parse", "HEAD")


class ClassifyPrPathsTests(unittest.TestCase):
    def run_cli(
        self,
        cwd: Path,
        base_sha: str,
        head_sha: str,
        env_overrides: dict[str, str] | None = None,
    ) -> tuple[subprocess.CompletedProcess[str], str]:
        with tempfile.NamedTemporaryFile("w+", encoding="utf-8", delete=False) as out_file:
            output_path = Path(out_file.name)
        try:
            env = {
                "PATH": os.environ.get("PATH", ""),
                "BASE_SHA": base_sha,
                "HEAD_SHA": head_sha,
                "GITHUB_OUTPUT": str(output_path),
            }
            if env_overrides:
                env.update(env_overrides)
            result = subprocess.run(
                [sys.executable, "-I", str(SCRIPT_PATH)],
                cwd=cwd,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            output_text = output_path.read_text(encoding="utf-8")
            return result, output_text
        finally:
            output_path.unlink(missing_ok=True)

    def test_allowed_single_prose_modification(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = init_repo(Path(tmp))
            base = commit_files(repo, {"docs/index.md": "v1\n"}, "init")
            head = commit_files(repo, {"docs/index.md": "v2\n"}, "update index")

            proc, github_output = self.run_cli(repo, base, head)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=true\n")

    def test_allowed_all_prose_add_modify_delete_and_diverged_base(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = init_repo(Path(tmp))
            commit_files(
                repo,
                {
                    "docs/dependency-pinning.md": "pin v1\n",
                    "docs/index.md": "index v1\n",
                    "Sources/App.swift": "// code\n",
                },
                "init",
            )
            run_git(repo, "checkout", "-b", "pr")
            commit_files(
                repo,
                {
                    "docs/architecture.md": "arch v1\n",
                    "docs/dependency-pinning.md": "pin v2\n",
                },
                "add and edit prose",
            )
            run_git(repo, "rm", "--", "docs/index.md")
            run_git(repo, "commit", "-m", "remove index")
            head = run_git(repo, "rev-parse", "HEAD")

            run_git(repo, "checkout", "main")
            base = commit_files(repo, {"Sources/App.swift": "// main moved\n"}, "main code change")

            proc, github_output = self.run_cli(repo, base, head)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=true\n")

    def test_refused_non_allowlisted_doc_or_asset(self) -> None:
        for rel in ("README.md", "docs/other.md", "docs/assets/diagram.svg"):
            with self.subTest(path=rel), tempfile.TemporaryDirectory() as tmp:
                repo = init_repo(Path(tmp))
                base = commit_files(repo, {"docs/index.md": "v1\n"}, "init")
                head = commit_files(repo, {rel: "changed\n"}, f"change {rel}")

                proc, github_output = self.run_cli(repo, base, head)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertEqual(github_output, "docs-only=false\n")

    def test_refused_mixed_prose_and_code_or_workflow(self) -> None:
        for other in ("Sources/Lib.swift", ".github/workflows/ci.yml"):
            with self.subTest(other=other), tempfile.TemporaryDirectory() as tmp:
                repo = init_repo(Path(tmp))
                base = commit_files(repo, {"docs/index.md": "v1\n"}, "init")
                head = commit_files(
                    repo,
                    {"docs/index.md": "v2\n", other: "change\n"},
                    "mixed change",
                )

                proc, github_output = self.run_cli(repo, base, head)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertEqual(github_output, "docs-only=false\n")

    def test_refused_executable_mode_on_allowlisted_doc(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = init_repo(Path(tmp))
            base = commit_files(repo, {"docs/index.md": "v1\n"}, "init")
            run_git(repo, "update-index", "--chmod=+x", "docs/index.md")
            run_git(repo, "commit", "-m", "make executable")
            head = run_git(repo, "rev-parse", "HEAD")

            proc, github_output = self.run_cli(repo, base, head)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=false\n")

    def test_refused_symlink_on_allowlisted_doc(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = init_repo(Path(tmp))
            base = commit_files(repo, {"README.md": "readme\n"}, "init")
            (repo / "docs").mkdir()
            os.symlink("../README.md", repo / "docs" / "index.md")
            run_git(repo, "add", "--", "docs/index.md")
            run_git(repo, "commit", "-m", "add symlink")
            head = run_git(repo, "rev-parse", "HEAD")

            proc, github_output = self.run_cli(repo, base, head)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=false\n")

    def test_refused_empty_diff(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = init_repo(Path(tmp))
            base = commit_files(repo, {"docs/index.md": "v1\n"}, "init")

            proc, github_output = self.run_cli(repo, base, base)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=false\n")

    def test_refused_invalid_sha_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = init_repo(Path(tmp))
            valid = commit_files(repo, {"docs/index.md": "v1\n"}, "init")
            bad_cases = [
                ("", valid),
                (valid, ""),
                ("main", valid),
                (valid, "A" * 40),
                (valid[:39], valid),
            ]
            for base, head in bad_cases:
                with self.subTest(base=base, head=head):
                    proc, github_output = self.run_cli(repo, base, head)
                    self.assertEqual(proc.returncode, 0, proc.stderr)
                    self.assertEqual(github_output, "docs-only=false\n")

    def test_refused_shallow_repository(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            upstream_root = tmp_path / "upstream"
            upstream_root.mkdir()
            upstream = init_repo(upstream_root)
            base = commit_files(upstream, {"docs/index.md": "v1\n"}, "init")
            head = commit_files(upstream, {"docs/index.md": "v2\n"}, "update")

            shallow = tmp_path / "shallow"
            subprocess.check_call(
                ["git", "clone", "--depth=1", f"file://{upstream}", str(shallow)],
                stderr=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
            )

            proc, github_output = self.run_cli(shallow, base, head)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=false\n")

    def test_refused_multiple_merge_bases(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = init_repo(Path(tmp))
            commit_files(repo, {"docs/index.md": "v0\n"}, "root")

            run_git(repo, "checkout", "-b", "branch-a")
            a1 = commit_files(repo, {"docs/architecture.md": "a1\n"}, "a1")

            run_git(repo, "checkout", "-b", "branch-b", "main")
            b1 = commit_files(repo, {"docs/dependency-pinning.md": "b1\n"}, "b1")

            run_git(repo, "checkout", "branch-a")
            run_git(repo, "merge", "--no-ff", "-m", "merge b1 into a", b1)
            a2 = run_git(repo, "rev-parse", "HEAD")

            run_git(repo, "checkout", "branch-b")
            run_git(repo, "merge", "--no-ff", "-m", "merge a1 into b", a1)
            b2 = run_git(repo, "rev-parse", "HEAD")

            proc, github_output = self.run_cli(repo, a2, b2)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=false\n")

    def test_error_missing_commit_sha_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = init_repo(Path(tmp))
            base = commit_files(repo, {"docs/index.md": "v1\n"}, "init")
            missing = "a" * 40

            proc, github_output = self.run_cli(repo, base, missing)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=false\n")

    def test_error_outside_git_repository_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            sha = "a" * 40
            proc, github_output = self.run_cli(Path(tmp), sha, sha)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=false\n")

    def test_error_missing_git_executable_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            sha = "a" * 40
            proc, github_output = self.run_cli(
                Path(tmp),
                sha,
                sha,
                env_overrides={"PATH": ""},
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(github_output, "docs-only=false\n")

    def test_error_unicode_and_os_error_in_classifier(self) -> None:
        classifier = load_classifier()
        sha = "a" * 40

        def bad_ascii(*args: str) -> bytes:
            if args[0] == "rev-parse":
                return b"false\n"
            if args[0] == "merge-base":
                return b"\xff\xfe\n"
            raise AssertionError(f"unexpected git args: {args}")

        with mock.patch.object(classifier, "git", side_effect=bad_ascii):
            self.assertFalse(classifier.classify(sha, sha))

        with mock.patch.object(classifier, "git", side_effect=OSError("git failed")):
            self.assertFalse(classifier.classify(sha, sha))

    def test_refused_malformed_diff_records(self) -> None:
        classifier = load_classifier()
        sha = "a" * 40

        for bad_diff in (
            b":100644 100644 " + b"a" * 40 + b" " + b"b" * 40 + b" M\0docs/index.md",
            b":100644 100644 " + b"a" * 40 + b" " + b"b" * 40 + b" M\0",
        ):

            def fake_git(*args: str, diff_bytes: bytes = bad_diff) -> bytes:
                if args[0] == "rev-parse":
                    return b"false\n"
                if args[0] == "merge-base":
                    return sha.encode("ascii") + b"\n"
                if args[0] == "diff":
                    return diff_bytes
                raise AssertionError(f"unexpected git args: {args}")

            patcher = mock.patch.object(classifier, "git", side_effect=fake_git)
            with self.subTest(diff=bad_diff), patcher:
                self.assertFalse(classifier.classify(sha, sha))


if __name__ == "__main__":
    unittest.main()
