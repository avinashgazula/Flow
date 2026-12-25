#!/usr/bin/env python3
"""Tests for release-guard.sh, and that CI looks at every folder the apps are built from. Run: python3 scripts/test_release_guard.py"""

import os
import re
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
GUARD = os.path.join(HERE, "release-guard.sh")


class ReleaseGuardTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.repo = os.path.join(self.folder.name, "repo")
        self.bin = os.path.join(self.folder.name, "bin")
        os.makedirs(self.bin)
        origin = os.path.join(self.folder.name, "origin.git")
        self.git("init", "-q", "--bare", origin, cwd=self.folder.name)
        self.git("init", "-q", self.repo, cwd=self.folder.name)
        self.git("remote", "add", "origin", origin)
        self.write("Flow/App.swift", "1")
        self.write(".gitignore", "build/\n")
        self.first = self.commit("one")

    def git(self, *args, cwd=None):
        identity = ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false"]
        return subprocess.run(["git", *identity, *args], cwd=cwd or self.repo, check=True, capture_output=True, text=True).stdout.strip()

    def write(self, path, text):
        full = os.path.join(self.repo, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w") as f:
            f.write(text)

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)
        return self.git("rev-parse", "HEAD")

    def gh(self, script):
        path = os.path.join(self.bin, "gh")
        with open(path, "w") as f:
            f.write("#!/bin/bash\n" + script)
        os.chmod(path, 0o755)

    def guard(self, *args):
        env = {**os.environ, "PATH": self.bin + os.pathsep + os.environ["PATH"]}
        return subprocess.run(["bash", GUARD, *args], cwd=self.repo, env=env, capture_output=True, text=True)

    def test_only_the_commit_itself_is_built(self):
        self.assertEqual(self.guard("clean").returncode, 0)
        self.write("build/log", "ignored")
        self.write("notes.txt", "not part of any app")
        self.assertEqual(self.guard("clean").returncode, 0)
        self.write("Flow/App.swift", "2")
        changed = self.guard("clean")
        self.assertEqual(changed.returncode, 1)
        self.assertIn("Flow/App.swift", changed.stderr)
        self.git("add", "Flow/App.swift")
        self.assertEqual(self.guard("clean").returncode, 1, "staged but not committed")
        self.commit("two")
        self.write("Shared/New.swift", "never added")
        extra = self.guard("clean")
        self.assertEqual(extra.returncode, 1)
        self.assertIn("Shared/New.swift", extra.stderr)

    def test_a_tag_names_the_commit_that_was_built(self):
        self.assertEqual(self.guard("tag", "v1", self.first).returncode, 0, "a free tag")
        self.git("tag", "v1")
        self.git("tag", "-a", "v2", "-m", "annotated")
        self.git("push", "-q", "origin", "v1", "v2")
        self.write("Flow/App.swift", "2")
        second = self.commit("two")
        for tag in ("v1", "v2"):
            self.assertEqual(self.guard("tag", tag, self.first).returncode, 0, tag)
            self.assertEqual(self.guard("tag", tag, second).returncode, 1, tag)
            self.git("tag", "-d", tag)
            self.assertEqual(self.guard("tag", tag, self.first).returncode, 0, f"{tag}, only on the server")
            self.assertEqual(self.guard("tag", tag, second).returncode, 1, f"{tag}, only on the server")

    def test_a_server_that_cannot_be_asked_is_not_a_free_tag(self):
        self.git("remote", "set-url", "origin", os.path.join(self.folder.name, "gone.git"))
        self.assertEqual(self.guard("tag", "v1", self.first).returncode, 1)

    def test_published_files_are_replaced_only_when_asked(self):
        self.gh("exit 1\n")
        self.assertEqual(self.guard("assets", "v1", "a/b").returncode, 0, "no release yet")
        self.gh("exit 0\n")
        self.assertEqual(self.guard("assets", "v1", "a/b").returncode, 0, "a release with no files")
        self.gh("echo Marquee-iOS.ipa\n")
        self.assertEqual(self.guard("assets", "v1", "a/b").returncode, 1)
        self.assertEqual(self.guard("assets", "v1", "a/b", "--replace").returncode, 0)


class CoveredFoldersTests(unittest.TestCase):
    """A folder project.yml builds from and CI doesn't look at is a change nobody tests."""

    def test_ci_looks_at_every_folder_the_apps_are_built_from(self):
        with open(os.path.join(ROOT, "project.yml")) as f:
            project = f.read()
        paths = re.findall(r"^\s+- path: (\S+)", project, re.M) + re.findall(r"^\s+path: (Packages/\S+)", project, re.M)
        folders = {p.split("/")[0] for p in paths}
        self.assertIn("Shared", folders)
        self.assertIn("Flow", folders)
        with open(os.path.join(ROOT, ".github/workflows/ci.yml")) as f:
            ci = f.read()
        with open(os.path.join(ROOT, ".github/workflows/ui-tests.yml")) as f:
            ui = f.read()
        compared = re.search(r"ci-already-passed\.sh ci\.yml (.*)", ci).group(1).split()
        for folder in folders:
            self.assertEqual(ci.count(f'- "{folder}/**"'), 2, f"{folder}: pushes and pull requests")
            self.assertIn(folder, compared)
            self.assertIn(f'- "{folder}/**"', ui, f"{folder}: the UI tests on a pull request")
        with open(GUARD) as f:
            guarded = re.search(r"--exclude-standard -- (.*)\)", f.read()).group(1).split()
        self.assertLessEqual(folders, set(guarded))


if __name__ == "__main__":
    unittest.main()
