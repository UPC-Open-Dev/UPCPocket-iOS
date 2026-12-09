"""Verify the content or GitHub provenance of a public iOS XCFramework."""

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile


REPOSITORY = "UPC-Open-Dev/UPCPocket-iOS"
WORKFLOW = ".github/workflows/kmp-ci.yml"
ARTIFACT = "UPCPocketKit-xcframework"
FRAMEWORK = "UPCPocketKit.xcframework"
STAMP = ".upcpocketkit-stamp"


def framework_sha256(framework):
    if framework.is_symlink() or not framework.is_dir():
        raise ValueError("Expected a regular XCFramework directory")
    digest = hashlib.sha256()
    for item in sorted(framework.rglob("*"), key=lambda path: path.relative_to(framework).as_posix()):
        if item.is_symlink():
            raise ValueError(f"Unexpected link in framework: {item.name}")
        if item.is_dir():
            continue
        if not item.is_file():
            raise ValueError(f"Unexpected file type in framework: {item.name}")
        file_digest = hashlib.sha256()
        with item.open("rb") as source:
            for chunk in iter(lambda: source.read(1024 * 1024), b""):
                file_digest.update(chunk)
        digest.update(item.relative_to(framework).as_posix().encode("utf-8") + b"\0")
        digest.update(file_digest.digest())
    return digest.hexdigest()


def check_run(run, run_id, commit):
    if (
        str(run.get("id")) != run_id
        or run.get("path") != WORKFLOW
        or run.get("event") != "push"
        or run.get("head_branch") != "main"
        or run.get("head_sha") != commit
        or run.get("status") != "completed"
        or run.get("conclusion") != "success"
        or any((run.get(key) or {}).get("full_name", "").lower() != REPOSITORY.lower()
               for key in ("repository", "head_repository"))
    ):
        raise ValueError("Choose a successful push on official main in KMP CI for this exact checkout")


def extract_framework(archive, destination):
    with tarfile.open(archive, mode="r:gz") as bundle:
        seen = set()
        for member in bundle:
            name = PurePosixPath(member.name)
            if name.is_absolute() or ".." in name.parts or "\\" in member.name:
                raise ValueError("Unexpected archive path")
            if not name.parts or name.parts[0] not in (FRAMEWORK, STAMP):
                continue
            if name.parts[0] == STAMP and (len(name.parts) != 1 or not member.isfile()):
                raise ValueError("Invalid framework stamp in archive")
            if name in seen or not (member.isfile() or member.isdir()):
                raise ValueError(f"Unexpected archive entry: {name}")
            seen.add(name)
            target = destination.joinpath(*name.parts)
            if member.isdir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with bundle.extractfile(member) as source, target.open("xb") as output:
                    shutil.copyfileobj(source, output)
                target.chmod(member.mode & 0o777)
    if not (destination / FRAMEWORK).is_dir() or not (destination / STAMP).is_file():
        raise ValueError("CI archive is missing the framework or its build stamp")


def download_ci(run_id, commit, destination):
    if not re.fullmatch(r"[1-9][0-9]*", run_id) or not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("CI import requires a numeric run ID and a Git checkout")
    result = subprocess.run(
        ["gh", "api", "--hostname", "github.com", f"repos/{REPOSITORY}/actions/runs/{run_id}"],
        check=True, capture_output=True, text=True, encoding="utf-8",
    )
    check_run(json.loads(result.stdout), run_id, commit)
    with tempfile.TemporaryDirectory(prefix="upcpocket-ci-") as scratch:
        subprocess.run(
            ["gh", "run", "download", run_id, "--repo", f"github.com/{REPOSITORY}",
             "--name", ARTIFACT, "--dir", scratch],
            check=True,
        )
        extract_framework(Path(scratch) / f"{FRAMEWORK}.tar.gz", destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    sha = commands.add_parser("sha256")
    sha.add_argument("framework", type=Path)
    ci = commands.add_parser("download-ci")
    ci.add_argument("run_id")
    ci.add_argument("commit")
    ci.add_argument("destination", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "sha256":
            print(framework_sha256(args.framework))
        else:
            download_ci(args.run_id, args.commit, args.destination)
    except subprocess.CalledProcessError as error:
        print(f"Error: GitHub CLI request failed (exit {error.returncode}). Check GitHub login and artifact availability.", file=sys.stderr)
        return 1
    except (OSError, ValueError, tarfile.TarError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
