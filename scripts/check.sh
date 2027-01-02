#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [[ -f "$HOME/.local/share/swiftly/env.sh" ]]; then
  # shellcheck source=/dev/null
  . "$HOME/.local/share/swiftly/env.sh"
fi

echo "==> 1/3 Running Linux tests (swift test)"
swift test

echo "==> 2/3 Building iOS app target (xtool dev build)"
xtool dev build

APP_BIN="$REPO_ROOT/xtool/OpenJumpApple.app/OpenJumpApple"
if [[ ! -f "$APP_BIN" ]]; then
  echo "ERROR: Built binary not found at $APP_BIN" >&2
  exit 1
fi

echo "==> 3/3 Verifying iOS 16 SwiftUICore weak-link compatibility"
python3 - "$APP_BIN" <<'PY'
import subprocess
import sys

path = sys.argv[1]

hdr = subprocess.run(
    ["llvm-objdump", "--macho", "--private-headers", path],
    capture_output=True,
    text=True,
    check=True,
)
lines = hdr.stdout.splitlines()
hard_linked = False
weak_linked = False
for i, line in enumerate(lines):
    if "SwiftUICore.framework/SwiftUICore" in line:
        window = "\n".join(lines[max(0, i - 4) : i + 1])
        if "LC_LOAD_WEAK_DYLIB" in window:
            weak_linked = True
        elif "LC_LOAD_DYLIB" in window:
            hard_linked = True

if hard_linked:
    print("FAIL: SwiftUICore.framework is hard-linked (LC_LOAD_DYLIB) — will crash dyld on iOS 16!", file=sys.stderr)
    sys.exit(1)

nm = subprocess.run(["llvm-nm", "-m", "-u", path], capture_output=True, text=True, check=True)
non_weak_syms = [
    line for line in nm.stdout.splitlines()
    if "SwiftUICore" in line and "weak external" not in line
]
if non_weak_syms:
    print("FAIL: Non-weak SwiftUICore symbol(s) found:", file=sys.stderr)
    for sym in non_weak_syms:
        print(f"  {sym}", file=sys.stderr)
    sys.exit(1)

status = "LC_LOAD_WEAK_DYLIB" if weak_linked else "not referenced"
print(f"OK: SwiftUICore is {status} with 0 non-weak external symbols.")
PY

echo "==> All checks passed."
