import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest


SCRIPT_DIR = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("framework_artifact", SCRIPT_DIR / "framework-artifact.py")
artifact = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(artifact)
HEAD = "a" * 40
RUN_ID = "123"
BASH = os.environ.get("UPCP_TEST_BASH") or shutil.which("bash")


def official_run(head=HEAD):
    return {
        "id": int(RUN_ID),
        "path": artifact.WORKFLOW,
        "event": "push",
        "head_branch": "main",
        "head_sha": head,
        "status": "completed",
        "conclusion": "success",
        "repository": {"full_name": artifact.REPOSITORY},
        "head_repository": {"full_name": artifact.REPOSITORY},
    }


class ProvenanceTest(unittest.TestCase):
    def test_only_successful_official_main_push_for_this_commit(self):
        artifact.check_run(official_run(), RUN_ID, HEAD)
        cases = {
            "id": 999,
            "path": ".github/workflows/another.yml",
            "event": "pull_request",
            "head_branch": "release",
            "head_sha": "b" * 40,
            "status": "in_progress",
            "conclusion": "failure",
            "head_repository": {"full_name": "other/UPCPocket-iOS"},
            "repository": None,
        }
        for key, value in cases.items():
            with self.subTest(key=key), self.assertRaises(ValueError):
                artifact.check_run({**official_run(), key: value}, RUN_ID, HEAD)

    def test_digest_is_portable_and_includes_headers(self):
        with tempfile.TemporaryDirectory() as temp:
            one, two = (Path(temp) / path for path in ("one", "two"))
            for folder in (one, two):
                folder.mkdir()
                (folder / "Info.plist").write_bytes(b"info")
                (folder / "UPCPocketKit.h").write_bytes(b"header")
            self.assertEqual(artifact.framework_sha256(one), artifact.framework_sha256(two))
            (two / "UPCPocketKit.h").write_bytes(b"new header")
            self.assertNotEqual(artifact.framework_sha256(one), artifact.framework_sha256(two))

    def test_old_archive_without_stamp_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            archive = Path(temp) / "archive.tar.gz"
            source = Path(temp) / "source"
            source.mkdir()
            with tarfile.open(archive, "w:gz") as bundle:
                bundle.add(source, arcname=artifact.FRAMEWORK)
            with self.assertRaisesRegex(ValueError, "missing the framework or its build stamp"):
                artifact.extract_framework(archive, Path(temp) / "destination")


@unittest.skipUnless(BASH, "Bash is required to exercise prepare-ios.sh")
class PrepareScriptTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for directory in ("scripts", "tools", "shared/src", "gradle", "iosApp"):
            (self.root / directory).mkdir(parents=True)
        for name in ("prepare-ios.sh", "framework-artifact.py"):
            shutil.copyfile(SCRIPT_DIR / name, self.root / "scripts" / name)
        self.output = self.root / "iosApp" / "Frameworks"
        self.built = self.root / "shared" / "build" / "XCFrameworks" / "release" / artifact.FRAMEWORK
        self.write("shared/src/Sample.kt", "class Sample\n")
        for name in (
            "Info.plist",
            "ios-arm64/UPCPocketKit.framework/UPCPocketKit",
            "ios-arm64_x86_64-simulator/UPCPocketKit.framework/UPCPocketKit",
            "ios-arm64/UPCPocketKit.framework/Headers/UPCPocketKit.h",
        ):
            self.write(self.built.relative_to(self.root) / name, "fixture\n")
        self.git("init", "-q")
        self.git("commit", "--allow-empty", "-qm", "Build fixture")
        self.head = self.git("rev-parse", "HEAD")
        self.executable("gradlew", '[[ "$*" == *-Pupcpocket.edition=publicOss* ]]')
        self.executable("tools/xcodebuild", 'printf "Xcode fixture\\n"')
        self.executable("tools/xcrun", "exit 0")
        self.executable("tools/ditto", 'cp -R "$1" "$2"')
        self.executable(
            "tools/python3",
            'if [[ "$2" == download-ci ]]; then\n'
            '    exec "$TEST_PYTHON" "$TEST_CI_SHIM" "$@"\n'
            'fi\n'
            'exec "$TEST_PYTHON" "$@"',
        )
        if os.name == "nt":
            self.executable("tools/shasum", 'shift 2; exec sha256sum "$@"')
        self.write("tools/ci-shim.py", """import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import sys
from unittest.mock import patch

sys.argv = sys.argv[1:]
spec = importlib.util.spec_from_file_location("framework_artifact", sys.argv[0])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

def github(command, **kwargs):
    if command[1] == "api":
        return subprocess.CompletedProcess(command, 0, Path(os.environ["TEST_RUN"]).read_text())
    if command[1:3] == ["run", "download"]:
        shutil.copyfile(os.environ["TEST_TAR"], Path(command[-1]) / "UPCPocketKit.xcframework.tar.gz")
        return subprocess.CompletedProcess(command, 0)
    raise AssertionError(command)

with patch.object(module.subprocess, "run", side_effect=github):
    sys.exit(module.main())
""")
        self.write("run.json", json.dumps(official_run(self.head)))
        self.env = dict(os.environ, PATH=str(self.root / "tools") + os.pathsep + os.environ["PATH"])
        self.env.update(TEST_PYTHON=Path(sys.executable).as_posix(),
                        TEST_CI_SHIM=(self.root / "tools" / "ci-shim.py").as_posix(),
                        TEST_RUN=(self.root / "run.json").as_posix(), TEST_TAR=(self.root / "ci.tar.gz").as_posix())

    def git(self, *args):
        return subprocess.run(
            ["git", "-c", "user.name=Framework Test", "-c", "user.email=framework-test@example.invalid",
             "-c", "commit.gpgsign=false", "-C", str(self.root), *args],
            check=True, capture_output=True, text=True,
        ).stdout.strip()

    def write(self, name, content):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content.encode("utf-8"))

    def executable(self, name, code):
        self.write(name, "#!/usr/bin/env bash\nset -euo pipefail\n" + code + "\n")
        (self.root / name).chmod(0o755)

    def prepare(self, *args, error=None):
        run = subprocess.run(
            [BASH, (self.root / "scripts" / "prepare-ios.sh").as_posix(), "--skip-xcodegen", *args],
            cwd=self.root, env=self.env, capture_output=True, text=True, encoding="utf-8",
        )
        if error is None:
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        else:
            self.assertNotEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn(error, run.stderr)

    def bundle(self):
        with tarfile.open(self.root / "ci.tar.gz", "w:gz") as archive:
            archive.add(self.output / artifact.FRAMEWORK, arcname=artifact.FRAMEWORK)
            archive.add(self.output / artifact.STAMP, arcname=artifact.STAMP)

    def test_reject_local_import_and_changed_staged_header(self):
        self.prepare("--from", "anything", error="unverified local framework imports")
        self.prepare("--allow-prebuilt", error="unverified local framework imports")
        self.prepare("--build")
        self.prepare()
        header = self.output / artifact.FRAMEWORK / "ios-arm64/UPCPocketKit.framework/Headers/UPCPocketKit.h"
        header.write_bytes(b"changed\n")
        self.prepare(error="XCFramework SHA-256 mismatch")

    def test_only_verified_ci_artifact_replaces_staged_framework(self):
        self.prepare("--build")
        self.bundle()
        self.prepare("--from-ci", RUN_ID)
        self.prepare()
        stamp = self.output / artifact.STAMP
        public_stamp = stamp.read_bytes()
        stamp.write_bytes(public_stamp.replace(b"edition=publicOss", b"edition=privateFull"))
        self.bundle()
        stamp.write_bytes(public_stamp)
        self.prepare("--from-ci", RUN_ID, error="does not match this public checkout")
        self.prepare()

    def test_reject_changed_checkout_and_dirty_sources(self):
        self.prepare("--build")
        self.git("commit", "--allow-empty", "-qm", "Different checkout")
        self.prepare(error="does not match this public checkout")
        self.git("checkout", "-q", "--detach", self.head)
        self.write("shared/src/Sample.kt", "class Changed\n")
        self.prepare(error="does not match this public checkout")


if __name__ == "__main__":
    unittest.main()
