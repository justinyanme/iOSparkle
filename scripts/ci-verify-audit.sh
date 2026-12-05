#!/usr/bin/env bash
set -euo pipefail

temp_option=${1:-}
if (( $# > 1 )) || [[ -n "$temp_option" && "$temp_option" != "--keep-temp" ]]; then
    printf 'Usage: %s [--keep-temp]\n' "$0" >&2
    exit 2
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if ! command -v jq >/dev/null; then
    printf 'jq is required to verify the App Store Audit JSON reports.\n' >&2
    exit 1
fi

temp_root=${TMPDIR:-/tmp}
TMP_WORK=$(mktemp -d "${temp_root%/}/iosparkle-audit.XXXXXX")
cleanup() {
    if [[ "$temp_option" == "--keep-temp" ]]; then
        printf 'Kept verification artifacts in %s\n' "$TMP_WORK"
    else
        rm -rf -- "$TMP_WORK"
    fi
}
trap cleanup EXIT
TMP_DD="$TMP_WORK/DerivedData"
TMP_ARCHIVES="$TMP_WORK/Archives"
# Xcode normally gives each archive scheme and configuration a separate products directory.
TMP_PRODUCTS="$TMP_DD/Build/Products/iphoneos"
mkdir -p "$TMP_ARCHIVES"

archive() {
    local project=$1 scheme=$2
    printf '\nArchiving %s (%s)\n' "$scheme" "$project"
    # Keep dSYMs where Xcode collects them for each archive.
    xcodebuild -quiet \
        -project "Examples/$project/$project.xcodeproj" \
        -scheme "$scheme" \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "$TMP_DD" \
        -archivePath "$TMP_ARCHIVES/$scheme.xcarchive" \
        CONFIGURATION_BUILD_DIR="$TMP_PRODUCTS" \
        'DWARF_DSYM_FOLDER_PATH=$(BUILD_DIR)/$(CONFIGURATION)$(EFFECTIVE_PLATFORM_NAME)' \
        CODE_SIGNING_ALLOWED=NO \
        archive
}

require_ota_findings() {
    local scheme=$1 report="$TMP_WORK/$1.json" status=0
    "$IOSPARKLE_BIN" audit-appstore "$TMP_ARCHIVES/$scheme.xcarchive" --json > "$report" || status=$?
    cat "$report"

    # Require real OTA findings so a missing archive or unreadable dSYM cannot satisfy the control.
    if (( status == 0 )) || ! jq -e '
        .artifactType == "xcarchive" and .passed == false
        and .checks.machOBytes.status == "fail"
        and any(.checks.machOBytes.findings[]; .marker != null and .hitCount > 0)
        and .checks.dsymSymbols.status == "fail"
        and any(.checks.dsymSymbols.findings[]; .message | startswith("Found iOSparkle symbol "))
    ' "$report" >/dev/null; then
        printf 'Expected %s to be rejected for OTA code in Mach-O bytes and dSYM symbols (exit %s).\n' "$scheme" "$status" >&2
        return 1
    fi
    printf 'Rejected %s (exit %s, machOBytes and dsymSymbols failed).\n' "$scheme" "$status"
}

printf 'Testing the library and CLI\n'
swift test
swift test --package-path cli

printf '\nBuilding the release CLI\n'
swift build -c release --package-path cli
IOSPARKLE_BIN="$(swift build -c release --package-path cli --show-bin-path)/iosparkle"

printf '\nArchiving development builds first in shared DerivedData\n'
archive DualTargetSample SampleAppDev
archive SingleTargetSample SingleSampleApp-DevOTA

if [[ ! -d "$TMP_PRODUCTS/iOSparkle.swiftmodule" || ! -f "$TMP_PRODUCTS/iOSparkle.o" ]]; then
    printf 'Expected iOSparkle.swiftmodule and iOSparkle.o in %s before building the shipping archives.\n' "$TMP_PRODUCTS" >&2
    exit 1
fi
printf 'Confirmed iOSparkle.swiftmodule and iOSparkle.o in shared build products.\n'

printf '\nArchiving shipping builds in the same DerivedData\n'
archive DualTargetSample SampleApp
archive SingleTargetSample SingleSampleApp

printf '\nNegative controls (shipping archives must pass)\n'
"$IOSPARKLE_BIN" audit-appstore "$TMP_ARCHIVES/SampleApp.xcarchive"
"$IOSPARKLE_BIN" audit-appstore "$TMP_ARCHIVES/SingleSampleApp.xcarchive"

printf '\nPositive controls (development archives must be rejected)\n'
require_ota_findings SampleAppDev
require_ota_findings SingleSampleApp-DevOTA
printf '\nAll App Store Audit controls passed.\n'
