#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [[ -f "$HOME/.local/share/swiftly/env.sh" ]]; then
  # shellcheck source=/dev/null
  . "$HOME/.local/share/swiftly/env.sh"
fi

BUILD=false
CONFIGURATION="debug"
UDID=""
TEAM_ID=""
DRY_RUN=false

usage() {
  cat <<'EOF'
Usage: ./scripts/install-iphone-offline.sh [options]

Signs xtool/OpenJumpApple.app offline with zsign using the local xtool
certificate/key and the newest still-valid provisioning profile matching
(TEAM_ID, BUNDLE_ID, UDID) from the connected iPhone/iPad (via
`pymobiledevice3 provision dump`) or from xtool/OpenJumpApple.ipa, then
installs it over USB with pymobiledevice3.
Useful when ani.sidestore.io is unavailable (e.g. HTTP 502 / 503).

Options:
  --build                        Run `xtool dev build` before signing/installing
  -c, --configuration <cfg>      Build configuration for --build (debug|release; default: debug)
  -u, --udid <UDID>              Override USB device UDID (default: auto-detect via `xtool devices`)
  -t, --team <TEAM_ID>           Override xtool Team ID (default: auto-detect via `xtool auth status`)
  --dry-run                      Validate device, cert/key, bundle ID, and profile expiry without installing
  -h, --help                     Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build)
      BUILD=true
      shift
      ;;
    -c|--configuration)
      [[ $# -ge 2 ]] || { echo "ERROR: Missing value for $1" >&2; exit 1; }
      CONFIGURATION="$2"
      shift 2
      ;;
    -u|--udid)
      [[ $# -ge 2 ]] || { echo "ERROR: Missing value for $1" >&2; exit 1; }
      UDID="$2"
      shift 2
      ;;
    -t|--team)
      [[ $# -ge 2 ]] || { echo "ERROR: Missing value for $1" >&2; exit 1; }
      TEAM_ID="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

case "$CONFIGURATION" in
  debug|release) ;;
  *) echo "ERROR: --configuration must be 'debug' or 'release' (got '$CONFIGURATION')" >&2; exit 1 ;;
esac

for cmd in xtool zsign pymobiledevice3 unzip zip python3; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: Required command not found: $cmd" >&2
    exit 1
  fi
done

if [[ "$BUILD" == true ]]; then
  echo "==> Building iOS app (xtool dev build --configuration $CONFIGURATION)"
  xtool dev build --configuration "$CONFIGURATION"
fi

APP_SRC="$REPO_ROOT/xtool/OpenJumpApple.app"
IPA_SRC="$REPO_ROOT/xtool/OpenJumpApple.ipa"

if [[ ! -d "$APP_SRC" ]]; then
  echo "ERROR: Built app not found at $APP_SRC (run with --build or 'xtool dev build')" >&2
  exit 1
fi

if [[ -z "$UDID" ]]; then
  DEVICES_OUT="$(xtool devices)"
  UDID="$(python3 - "$DEVICES_OUT" <<'PY'
import re, sys
text = sys.argv[1]
matches = re.findall(r"\b([0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|[0-9A-Fa-f]{40})\b", text)
print(matches[0] if matches else "")
PY
)"
  if [[ -z "$UDID" ]]; then
    echo "ERROR: Could not auto-detect a connected iOS device from 'xtool devices':" >&2
    echo "$DEVICES_OUT" >&2
    exit 1
  fi
fi

if [[ -z "$TEAM_ID" ]]; then
  AUTH_OUT="$(xtool auth status 2>/dev/null || true)"
  TEAM_ID="$(python3 - "$AUTH_OUT" "$HOME/.config/xtool/data" <<'PY'
import pathlib, re, sys
auth_text = sys.argv[1]
data_dir = pathlib.Path(sys.argv[2])
m = re.search(r"Team ID:\s*([A-Z0-9]{10})\b", auth_text)
if m:
    print(m.group(1))
    sys.exit(0)
if data_dir.is_dir():
    candidates = [p.name for p in data_dir.iterdir() if p.is_file() and re.fullmatch(r"[A-Z0-9]{10}", p.name)]
    if len(candidates) == 1:
        print(candidates[0])
        sys.exit(0)
print("")
PY
)"
  if [[ -z "$TEAM_ID" ]]; then
    echo "ERROR: Could not auto-detect xtool Team ID. Pass --team <TEAM_ID>." >&2
    exit 1
  fi
fi

XTOOL_DATA="$HOME/.config/xtool/data/$TEAM_ID"
if [[ ! -f "$XTOOL_DATA" ]]; then
  echo "ERROR: xtool credential plist not found at $XTOOL_DATA" >&2
  exit 1
fi

BASE_BUNDLE_ID="$(python3 - "$REPO_ROOT/xtool.yml" <<'PY'
import pathlib, re, sys
yml = pathlib.Path(sys.argv[1])
if yml.is_file():
    m = re.search(r"^\s*bundleID:\s*([^\s#]+)", yml.read_text(encoding="utf-8"), re.M)
    if m:
        print(m.group(1).strip("'\""))
        sys.exit(0)
print("com.openjump.app")
PY
)"
BUNDLE_ID="XTL-${TEAM_ID}.${BASE_BUNDLE_ID}"

WORK="$(mktemp -d)"
chmod 700 "$WORK"
cleanup() {
  rm -rf "$WORK" "$REPO_ROOT/.zsign_cache" "$REPO_ROOT/xtool/.zsign_cache"
}
trap cleanup EXIT

python3 - "$XTOOL_DATA" "$WORK" <<'PY'
import pathlib, plistlib, sys
obj = plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes())
work = pathlib.Path(sys.argv[2])
cert = obj["certificate"]
key = obj["privateKey"]["data"]
if isinstance(cert, str):
    cert = cert.encode()
if isinstance(key, str):
    key = key.encode()
cert_path = work / "cert.der"
key_path = work / "key.pem"
cert_path.write_bytes(cert)
key_path.write_bytes(key)
cert_path.chmod(0o600)
key_path.chmod(0o600)
PY

mkdir -p "$WORK/device-profiles"
chmod 700 "$WORK/device-profiles"
pymobiledevice3 provision dump --udid "$UDID" "$WORK/device-profiles" >/dev/null 2>&1 || true

if [[ -f "$IPA_SRC" ]]; then
  unzip -p "$IPA_SRC" "Payload/OpenJumpApple.app/embedded.mobileprovision" > "$WORK/ipa.mobileprovision" 2>/dev/null || rm -f "$WORK/ipa.mobileprovision"
fi

PROFILE_INFO="$(python3 - "$WORK" "$TEAM_ID" "$BUNDLE_ID" "$UDID" <<'PY'
import datetime, pathlib, plistlib, shutil, sys

work = pathlib.Path(sys.argv[1])
team_id = sys.argv[2]
bundle_id = sys.argv[3]
udid = sys.argv[4]
expected_app_id = f"{team_id}.{bundle_id}"
now = datetime.datetime.now(datetime.timezone.utc)

candidates = []
dev_dir = work / "device-profiles"
if dev_dir.is_dir():
    for p in sorted(dev_dir.glob("*.mobileprovision")):
        candidates.append(("device", p))
ipa_profile = work / "ipa.mobileprovision"
if ipa_profile.is_file():
    candidates.append(("ipa", ipa_profile))

best = None
for source, path in candidates:
    try:
        raw = path.read_bytes()
        s = raw.find(b"<?xml")
        e = raw.find(b"</plist>") + len(b"</plist>")
        if s < 0 or e < len(b"</plist>"):
            continue
        pl = plistlib.loads(raw[s:e])
    except Exception:
        continue
    exp = pl.get("ExpirationDate")
    if exp is None:
        continue
    exp_utc = exp.replace(tzinfo=datetime.timezone.utc) if exp.tzinfo is None else exp.astimezone(datetime.timezone.utc)
    if exp_utc <= now:
        continue
    ent = pl.get("Entitlements") or {}
    if ent.get("application-identifier") != expected_app_id:
        continue
    devices = pl.get("ProvisionedDevices") or []
    if udid not in devices:
        continue
    if best is None or exp_utc > best[0]:
        best = (exp_utc, source, path, exp)

if best is None:
    sys.exit(
        f"ERROR: No valid unexpired provisioning profile found for {expected_app_id} "
        f"and device {udid} on the device or in xtool/OpenJumpApple.ipa. "
        f"Run 'xtool dev run' once while ani.sidestore.io is back online."
    )

exp_utc, source, path, raw_exp = best
dest = work / "dev.mobileprovision"
shutil.copyfile(path, dest)
dest.chmod(0o600)
print(f"Profile source:  {source}")
print(f"Profile expires: {raw_exp}")
PY
)"

echo "Device UDID:     $UDID"
echo "Team ID:         $TEAM_ID"
echo "Bundle ID:       $BUNDLE_ID"
echo "$PROFILE_INFO"

if [[ "$DRY_RUN" == true ]]; then
  echo "DRY_RUN_OK"
  exit 0
fi

mkdir -p "$WORK/Payload"
cp -a "$APP_SRC" "$WORK/Payload/OpenJumpApple.app"
zsign -k "$WORK/key.pem" -c "$WORK/cert.der" -m "$WORK/dev.mobileprovision" -b "$BUNDLE_ID" "$WORK/Payload/OpenJumpApple.app"

(cd "$WORK" && zip -qry signed.ipa Payload)

pymobiledevice3 apps install --udid "$UDID" "$WORK/signed.ipa"
echo "INSTALL_OK"
