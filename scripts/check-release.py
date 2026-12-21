"""Check the actual ZIP for unexpected files and common build-time data leaks."""
import re
import sys
import zipfile
from pathlib import Path

CONTENTS = "Diffr.app/Contents/"
FILES = {CONTENTS + name for name in (
    "Info.plist", "MacOS/Diffr", "Resources/Diffr.icns", "Resources/LICENSE",
    "_CodeSignature/CodeResources"
)}
DIRECTORIES = {str(parent) + "/" for name in FILES for parent in Path(name).parents
               if str(parent) != "."}
CHECKS = {
    "local path": rb"/(?:Users|home|private/var/folders|var/folders)/|[A-Z]:\\Users\\",
    "email address": rb"[a-z0-9._%+-]@[a-z0-9.-]{1,253}\.[a-z]{2,}\b",
    "private key": rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----",
    "credential": rb"github_pat_[a-z0-9_]{30,}|gh[pousr]_[a-z0-9]{30,}|AKIA[A-Z0-9]{16}|sk-(?:proj-)?[a-z0-9_-]{30,}",
}


def check(data, label):
    # Search both ordinary strings and ASCII embedded in UTF-16.
    compact = data.replace(b"\0", b"")
    for kind, pattern in CHECKS.items():
        if re.search(pattern, data, re.I) or re.search(pattern, compact, re.I):
            raise SystemExit(f"Potential {kind} in {label}. Inspect before distributing.")


def verify(path):
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        if (set(names) - DIRECTORIES != FILES or len(names) != len(set(names))
                or archive.comment):
            raise SystemExit("Unexpected ZIP contents or comment.")
        licence = Path(__file__).resolve().parents[1] / "LICENSE"
        if archive.read(CONTENTS + "Resources/LICENSE") != licence.read_bytes():
            raise SystemExit("Bundled licence differs from the repository LICENSE.")
        for item in archive.infolist():
            if item.comment or (item.external_attr >> 16) & 0o170000 == 0o120000:
                raise SystemExit("Unexpected ZIP comment or symbolic link.")
            check(archive.read(item), item.filename)
        check(path.read_bytes(), "ZIP metadata")
    print(f"Checked {path.name} for unexpected files, local paths, emails and credential patterns.")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python3 scripts/check-release.py path/to/Diffr.zip")
    verify(Path(sys.argv[1]))
