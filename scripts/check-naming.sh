#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."

/usr/bin/python3 - <<'PY'
import pathlib
import re
import sys

ROOT = pathlib.Path(".").resolve()
PATTERN = re.compile(r"eimg|eimaung|ei[\s_-]*maung", re.IGNORECASE)

SKIP_DIRS = {".git", "build"}
SKIP_FILES = {pathlib.Path("scripts/check-naming.sh")}

# Find exact line range of the "## 0.4.0" migration section in CHANGELOG.md.
changelog_lines = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8").splitlines()
migration_start = None
migration_end = len(changelog_lines) + 1
for i, line in enumerate(changelog_lines, start=1):
    if line.strip() == "## 0.4.0":
        migration_start = i
    elif migration_start is not None and line.startswith("## "):
        migration_end = i
        break

# Explicit, minimal allow-list for required MIT attribution & 0.4.0 migration guide.
def is_allowed(rel: pathlib.Path, line_no: int, line: str) -> bool:
    s = rel.as_posix()
    if s == "LICENSE" and line_no == 3 and "original MBoard core by Ei Maung, https://github.com/eimg/mboard" in line:
        return True
    if s == "README.md" and line_no == 15 and "Original MBoard Core" in line and "https://github.com/eimg/mboard" in line:
        return True
    if s == "HANDOFF.md" and line_no == 8 and "https://github.com/eimg/mboard.git" in line:
        return True
    if (
        s == "CHANGELOG.md"
        and migration_start is not None
        and migration_start < line_no < migration_end
        and "com.eimg.inputmethod.MBoard" in line
    ):
        return True
    return False

violations = []
for path in sorted(ROOT.rglob("*")):
    if not path.is_file():
        continue
    rel = path.relative_to(ROOT)
    if any(part in SKIP_DIRS for part in rel.parts) or rel in SKIP_FILES:
        continue
    try:
        text = path.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        continue
    for idx, line in enumerate(text.splitlines(), start=1):
        if PATTERN.search(line) and not is_allowed(rel, idx, line):
            violations.append(f"{rel}:{idx}: {line.strip()}")

if violations:
    print("FAIL: Disallowed upstream author/prefix references found:", file=sys.stderr)
    for v in violations:
        print(f"  {v}", file=sys.stderr)
    sys.exit(1)

# Verify consistent bundle prefix across all config, Swift, and script files.
EXPECTED_PREFIX = "com.jeffreythaw"
TARGETS = [
    ("MBoard.xcodeproj/project.pbxproj", re.compile(r"PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([A-Za-z0-9_.-]+)\.inputmethod\.MBoard;")),
    ("MBoard/Info.plist", re.compile(r"<(?:key|string)>([A-Za-z0-9_.-]+)\.inputmethod\.MBoard(?:\.(?:Burmese|English))?</(?:key|string)>")),
    ("MBoard/Resources/en.lproj/InfoPlist.strings", re.compile(r'"([A-Za-z0-9_.-]+)\.inputmethod\.MBoard(?:\.(?:Burmese|English))?"\s*=')),
    ("MBoard/MBoardInputController.swift", re.compile(r'"([A-Za-z0-9_.-]+)\.inputmethod\.MBoard\.(?:Burmese|English)"')),
    ("MBoard/StatusBarController.swift", re.compile(r'"([A-Za-z0-9_.-]+)\.inputmethod\.MBoard\.(?:Burmese|English)"')),
    ("MBoard/Core/LearnedWords.swift", re.compile(r'DispatchQueue\(label:\s*"([A-Za-z0-9_.-]+)\.mboard\.learned-words"\)')),
    ("install.sh", re.compile(r'([A-Za-z0-9_.-]+)\.inputmethod\.MBoard(?:\.Burmese)?')),
    ("scripts/install-latest.sh", re.compile(r'"([A-Za-z0-9_.-]+)\.inputmethod\.MBoard(?:\.(?:Burmese|English))?"')),
    ("release.sh", re.compile(r'([A-Za-z0-9_.-]+)\.inputmethod\.MBoard')),
    ("scripts/build-pkg.sh", re.compile(r'--identifier\s+"([A-Za-z0-9_.-]+)\.inputmethod\.MBoard\.pkg"')),
    ("MBoard/PostUpdateRegistrar.swift", re.compile(r'"([A-Za-z0-9_.-]+)\.inputmethod\.MBoard(?:\.(?:Burmese|English))?"')),
    ("tools/mboard-register.swift", re.compile(r'"([A-Za-z0-9_.-]+)\.inputmethod\.MBoard(?:\.(?:Burmese|English))?"')),
]

prefix_errors = []
for rel_str, regex in TARGETS:
    content = (ROOT / rel_str).read_text(encoding="utf-8")
    matches = regex.findall(content)
    if not matches:
        prefix_errors.append(f"{rel_str}: no bundle prefix found")
        continue
    bad = sorted(set(m for m in matches if m != EXPECTED_PREFIX))
    if bad:
        prefix_errors.append(f"{rel_str}: mismatched prefix(es) {bad} (expected {EXPECTED_PREFIX})")

if prefix_errors:
    print("FAIL: Bundle prefix consistency check failed:", file=sys.stderr)
    for e in prefix_errors:
        print(f"  {e}", file=sys.stderr)
    sys.exit(1)

print(f"check-naming: OK (prefix={EXPECTED_PREFIX}, attribution allow-list verified)")
PY

if command -v plutil >/dev/null 2>&1; then
    plutil -lint MBoard/Info.plist MBoard/Resources/en.lproj/InfoPlist.strings
else
    echo "check-naming: skipping plutil -lint (plutil not available on $(uname -s))"
fi
