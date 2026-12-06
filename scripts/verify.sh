#!/usr/bin/env bash
set -euo pipefail

mode="full"
if (( $# == 0 )); then
    mode="full"
elif (( $# == 1 )) && [[ "$1" == "--fast" ]]; then
    mode="fast"
elif (( $# == 1 )) && [[ "$1" == "--full" ]]; then
    mode="full"
else
    printf 'Usage: %s [--fast | --full]\n' "$0" >&2
    exit 2
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."

ensure_git_hooks() {
    if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        return 0
    fi
    local current_hooks_path
    current_hooks_path=$(git config --get core.hooksPath || true)
    if [[ "$current_hooks_path" != ".githooks" ]]; then
        git config core.hooksPath .githooks
    fi
}

select_simulator_udid() {
    if [[ -n "${IOSPARKLE_SIMULATOR_UDID:-}" ]]; then
        printf 'Using IOSPARKLE_SIMULATOR_UDID=%s\n' "$IOSPARKLE_SIMULATOR_UDID" >&2
        printf '%s\n' "$IOSPARKLE_SIMULATOR_UDID"
        return 0
    fi

    python3 - <<'PY'
import json
import re
import subprocess
import sys

raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
data = json.loads(raw)
candidates = []

for runtime_id, devices in data.get("devices", {}).items():
    match = re.search(r"SimRuntime\.iOS-(\d+(?:-\d+)*)", runtime_id)
    if not match:
        continue
    version = tuple(int(part) for part in match.group(1).split("-"))
    is_standard_runtime = re.fullmatch(r".*SimRuntime\.iOS-\d+(?:-\d+)*", runtime_id) is not None
    for device in devices:
        if not device.get("isAvailable", True):
            continue
        name = device.get("name", "")
        if "slot" in name.lower():
            continue
        if not name.startswith("iPhone"):
            continue
        is_booted = device.get("state") == "Booted"
        candidates.append((is_booted, is_standard_runtime, version, name, device["udid"], runtime_id, device.get("state", "")))

if not candidates:
    sys.stderr.write("No available standard iPhone simulator found. Set IOSPARKLE_SIMULATOR_UDID explicitly.\n")
    sys.exit(1)

best = max(candidates)
_, _, version, name, udid, _, state = best
version_str = ".".join(str(part) for part in version)
sys.stderr.write(f"Selected iOS Simulator: {name} (iOS {version_str}, {state}, {udid})\n")
print(udid)
PY
}

ensure_git_hooks

if [[ "$mode" == "fast" ]]; then
    printf 'Running fast local verification gate\n'
    swift test
    swift test --package-path cli
    python3 site/build.py
    python3 site/verify.py
    printf 'Fast local verification gate passed.\n'
    exit 0
fi

printf 'Running full local verification gate\n'
SIMULATOR_UDID=$(select_simulator_udid)

temp_root=${TMPDIR:-/tmp}
TMP_DD=$(mktemp -d "${temp_root%/}/iosparkle-sim-dd.XXXXXX")
cleanup() {
    rm -rf -- "$TMP_DD"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf '\nRunning iOS Simulator tests (UIKit + Swift Testing)\n'
xcodebuild test -quiet \
    -scheme iOSparkle \
    -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" \
    -derivedDataPath "$TMP_DD"

printf '\nRunning library/CLI tests and App Store Audit controls\n'
./scripts/ci-verify-audit.sh

printf '\nRunning site verification\n'
./scripts/verify-site.sh

printf '\nFull local verification gate passed.\n'
