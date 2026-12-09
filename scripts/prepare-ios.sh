#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FRAMEWORK_DIR="$ROOT_DIR/iosApp/Frameworks"
FRAMEWORK_NAME="UPCPocketKit.xcframework"
FRAMEWORK_DEST="$FRAMEWORK_DIR/$FRAMEWORK_NAME"
STAMP_NAME=".upcpocketkit-stamp"
STAMP_FILE="$FRAMEWORK_DIR/$STAMP_NAME"
DEFAULT_RELEASE_FRAMEWORK="$ROOT_DIR/shared/build/XCFrameworks/release/UPCPocketKit.xcframework"
ARTIFACT_HELPER="$ROOT_DIR/scripts/framework-artifact.py"

BUILD_FRAMEWORK=0
SKIP_XCODEGEN=0
CI_RUN=""

usage() {
    cat <<'EOF'
Usage: scripts/prepare-ios.sh [--build | --from-ci <run-id>] [--skip-xcodegen]

Options:
  --build           Build and stage the public Release XCFramework.
  --from-ci <id>     Download and verify the official public main-branch artifact
                    for the current commit. Requires authenticated GitHub CLI.
  With neither option, verify and reuse the previously staged public framework.
  --skip-xcodegen   Stage/verify framework only without running xcodegen generate.
  -h, --help        Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --build)
            BUILD_FRAMEWORK=1
            shift
            ;;
        --from-ci)
            if [[ $# -lt 2 || ! "$2" =~ ^[1-9][0-9]*$ || -n "$CI_RUN" ]]; then
                echo "Error: --from-ci requires one numeric GitHub Actions run ID" >&2
                exit 2
            fi
            CI_RUN="$2"
            shift 2
            ;;
        --from|--allow-prebuilt)
            echo "Error: unverified local framework imports are disabled. Use --build or --from-ci <run-id>." >&2
            exit 2
            ;;
        --skip-xcodegen)
            SKIP_XCODEGEN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: unknown argument '$1'" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$BUILD_FRAMEWORK" -eq 1 && -n "$CI_RUN" ]]; then
    echo "Error: --build and --from-ci cannot be combined" >&2
    exit 2
fi

compute_source_sha() {
    (
        cd "$ROOT_DIR"
        {
            find shared/src -type f
            find gradle -type f
            for f in shared/build.gradle.kts settings.gradle.kts build.gradle.kts gradle.properties gradlew; do
                if [[ -f "$f" ]]; then
                    echo "$f"
                fi
            done
        } | LC_ALL=C sort | while IFS= read -r file; do
            shasum -a 256 "$file"
        done | shasum -a 256 | awk '{print $1}'
    )
}

verify_framework_slices() {
    local fw_dir="$1"
    local device_bin="$fw_dir/ios-arm64/UPCPocketKit.framework/UPCPocketKit"
    local sim_bin="$fw_dir/ios-arm64_x86_64-simulator/UPCPocketKit.framework/UPCPocketKit"

    if [[ ! -f "$fw_dir/Info.plist" ]]; then
        echo "Error: missing Info.plist in XCFramework at $fw_dir" >&2
        exit 1
    fi
    if [[ ! -f "$device_bin" || ! -f "$sim_bin" ]]; then
        echo "Error: missing device or simulator binary slice in $fw_dir" >&2
        exit 1
    fi
    xcrun lipo "$device_bin" -verify_arch arm64
    xcrun lipo "$sim_bin" -verify_arch arm64
    xcrun lipo "$sim_bin" -verify_arch x86_64
}

read_stamp() {
    awk -v key="$2" '
        index($0, key "=") == 1 { value = substr($0, length(key) + 2); count++ }
        END { if (count != 1) exit 1; print value }
    ' "$1"
}

verify_staged_framework() {
    local framework="$1" stamp="$2"
    local expected_sha actual_sha
    if [[ ! -f "$stamp" || -L "$stamp" ||
        "$(read_stamp "$stamp" stamp_version)" != 2 ||
        "$(read_stamp "$stamp" edition)" != publicOss ||
        "$(read_stamp "$stamp" git_head)" != "$CURRENT_GIT_HEAD" ||
        "$(read_stamp "$stamp" source_sha256)" != "$CURRENT_SOURCE_SHA" ]]; then
        echo "Error: framework build stamp does not match this public checkout. Use --build or --from-ci <run-id>." >&2
        return 1
    fi
    expected_sha="$(read_stamp "$stamp" framework_sha256)"
    actual_sha="$(python3 "$ARTIFACT_HELPER" sha256 "$framework")"
    if [[ ! "$expected_sha" =~ ^[0-9a-f]{64}$ || "$actual_sha" != "$expected_sha" ]]; then
        echo "Error: XCFramework SHA-256 mismatch. Rebuild or download it from official CI." >&2
        return 1
    fi
    verify_framework_slices "$framework"
    echo "Verified public XCFramework (framework_sha256=$actual_sha)"
}

write_local_stamp() {
    local stamp="$1" fw_sha="$2"
    local xcode_ver built_at
    xcode_ver="$(xcodebuild -version 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g; s/ *$//')"
    built_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    cat > "$stamp" <<EOF
stamp_version=2
edition=publicOss
source_sha256=$CURRENT_SOURCE_SHA
framework_sha256=$fw_sha
mode=local-build
git_head=$CURRENT_GIT_HEAD
xcode_version=$xcode_ver
built_at_utc=$built_at
EOF
}

install_staged_framework() {
    local candidate="$WORK_DIR/$FRAMEWORK_NAME" stamp="$WORK_DIR/$STAMP_NAME"
    local previous="$WORK_DIR/previous"
    verify_staged_framework "$candidate" "$stamp"
    if [[ -L "$STAMP_FILE" || ( -e "$STAMP_FILE" && ! -f "$STAMP_FILE" ) ]]; then
        echo "Error: expected a regular framework stamp at $STAMP_FILE" >&2
        return 1
    fi
    if [[ -e "$FRAMEWORK_DEST" || -L "$FRAMEWORK_DEST" ]]; then
        mv "$FRAMEWORK_DEST" "$previous"
    fi
    if ! mv "$candidate" "$FRAMEWORK_DEST" || ! mv -f "$stamp" "$STAMP_FILE"; then
        rm -rf "$FRAMEWORK_DEST"
        if [[ -e "$previous" || -L "$previous" ]]; then
            mv "$previous" "$FRAMEWORK_DEST"
        fi
        return 1
    fi
}

if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "Error: xcodebuild not found in PATH" >&2
    exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
    echo "Error: python3 not found in PATH" >&2
    exit 1
fi

CURRENT_SOURCE_SHA="$(compute_source_sha)"
CURRENT_GIT_HEAD="$(git -C "$ROOT_DIR" rev-parse --verify HEAD 2>/dev/null || echo unknown)"

if [[ "$BUILD_FRAMEWORK" -eq 1 || -n "$CI_RUN" ]]; then
    mkdir -p "$FRAMEWORK_DIR"
    WORK_DIR="$(mktemp -d "$FRAMEWORK_DIR/.prepare-ios.XXXXXXXX")"
    trap 'rm -rf "$WORK_DIR"' EXIT
    if [[ "$BUILD_FRAMEWORK" -eq 1 ]]; then
        echo "Building public UPCPocketKit Release XCFramework..."
        (
            cd "$ROOT_DIR"
            ./gradlew :shared:assembleUPCPocketKitReleaseXCFramework \
                -Pupcpocket.edition=publicOss -Pupcpocket.privateOverlayDir= \
                --no-daemon --max-workers=1 -Dorg.gradle.jvmargs=-Xmx4g
        )
        if [[ "$(compute_source_sha)" != "$CURRENT_SOURCE_SHA" ]]; then
            echo "Error: framework inputs changed during the build. Run --build again." >&2
            exit 1
        fi
        FW_SHA="$(python3 "$ARTIFACT_HELPER" sha256 "$DEFAULT_RELEASE_FRAMEWORK")"
        ditto "$DEFAULT_RELEASE_FRAMEWORK" "$WORK_DIR/$FRAMEWORK_NAME"
        write_local_stamp "$WORK_DIR/$STAMP_NAME" "$FW_SHA"
    else
        python3 "$ARTIFACT_HELPER" download-ci "$CI_RUN" "$CURRENT_GIT_HEAD" "$WORK_DIR"
    fi
    install_staged_framework
else
    verify_staged_framework "$FRAMEWORK_DEST" "$STAMP_FILE"
fi

if [[ "$SKIP_XCODEGEN" -eq 0 ]]; then
    if ! command -v xcodegen >/dev/null 2>&1; then
        echo "Error: xcodegen not found. Install via 'brew install xcodegen'." >&2
        exit 1
    fi
    echo "XcodeGen $(xcodegen --version)"
    (cd "$ROOT_DIR/iosApp" && xcodegen generate)
fi

echo "iOS preparation complete."
