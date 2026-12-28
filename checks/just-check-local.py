"""Exercise the real check-local recipe with a disposable site and a recording nix."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


FAKE_NIX = """\
import json, os, subprocess, sys

with open("calls", "a") as log:
    print(json.dumps(sys.argv[1:]), file=log)

if sys.argv[1] == "eval":
    mode = os.environ["EVAL"]
    print("false" if mode == "false" else "true")
    if mode == "error":
        sys.exit(1)  # Even plausible stdout must not mask a failed evaluation.
    if mode == "true":
        # A second lookup of HEAD would now select a different revision.
        subprocess.run(["git", "-C", os.environ["SITE"], "commit", "-q",
                        "--allow-empty", "-m", "advance"], check=True)
"""


class CheckLocal(unittest.TestCase):
    def run_case(self, mode):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            shutil.copyfile("Justfile", root / "Justfile")
            bin_dir = root / "bin"
            bin_dir.mkdir()
            for tool in ("bash", "git", "just"):
                (bin_dir / tool).symlink_to(shutil.which(tool))
            nix = bin_dir / "nix"
            nix.write_text(f"#!{sys.executable}\n" + FAKE_NIX)
            nix.chmod(0o700)

            home = root / "home"
            site = home / "projects/personal/secrets"
            site.mkdir(parents=True)
            env = {"HOME": str(home), "PATH": str(bin_dir), "TMPDIR": tmp,
                   "GIT_CONFIG_NOSYSTEM": "1", "SITE": str(site), "EVAL": mode}

            def git(*args):
                return subprocess.check_output(["git", *args], cwd=site, env=env, text=True).strip()

            git("init", "-q")
            git("config", "user.name", "Fixture")
            git("config", "user.email", "fixture@example.invalid")
            git("commit", "-q", "--allow-empty", "-m", "initial")
            rev = git("rev-parse", "HEAD")

            log = root / "calls"
            log.touch()
            result = subprocess.run(
                ["just", "check-local"], cwd=root, env=env, capture_output=True, text=True
            )
            self.assertEqual(result.returncode == 0, mode == "true", result.stderr)
            calls = [json.loads(line) for line in log.read_text().splitlines()]
            flags = ["--offline", "--no-write-lock-file", "--override-input", "site",
                     f"git+file://{site}?rev={rev}"]
            expected = [["eval", *flags, "--json", ".#nixosConfigurations", "--apply",
                         "hosts: hosts ? desktop && hosts ? laptop"]]
            if mode == "true":
                self.assertNotEqual(git("rev-parse", "HEAD"), rev)
                expected.append(["flake", "check", *flags, "-L"])
            self.assertEqual(calls, expected, result.stderr)

    def test_rejects_example(self):
        self.run_case("false")

    def test_stops_on_eval_error(self):
        self.run_case("error")

    def test_checks_evaluated_revision_offline(self):
        self.run_case("true")


if __name__ == "__main__":
    unittest.main()
