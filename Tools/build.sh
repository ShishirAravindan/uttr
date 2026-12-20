#!/bin/bash
set -euo pipefail

# Default values
CONFIGURATION="Debug"
CLEAN=false
OPEN_APP=false
INSTALL=false
VERBOSE=false
DERIVED_DATA="${UTTR_DERIVED_DATA:-}"
VERSION="${UTTR_VERSION:-}"
BUILD_NUMBER="${UTTR_BUILD_NUMBER:-}"
SIGN_IDENTITY="${UTTR_SIGN_IDENTITY:-}"
SIGN_KEYCHAIN="${UTTR_SIGN_KEYCHAIN:-}"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
FINAL_APP_PATH="/Applications/uttr.app"

usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Build uttr from source"
    echo ""
    echo "Options:"
    echo "  -c, --configuration  Build configuration: Debug or Release (default: Debug)"
    echo "  -C, --clean          Clean build folder before building"
    echo "  -i, --install        Install the Release build to $FINAL_APP_PATH"
    echo "  -o, --open           Open the app after a successful build"
    echo "  -v, --verbose        Stream the full xcodebuild output"
    echo "  --derived-data DIR   DerivedData folder (env: UTTR_DERIVED_DATA; default: Xcode's)"
    echo "  --version X.Y.Z      Version to stamp (env: UTTR_VERSION; default: latest v* tag)"
    echo "  --build-number N     Build number to stamp (env: UTTR_BUILD_NUMBER; default: project's)"
    echo "  --sign-identity NAME Certificate that signs Release (env: UTTR_SIGN_IDENTITY; default: unsigned)"
    echo "  --sign-keychain PATH Keychain holding that certificate (env: UTTR_SIGN_KEYCHAIN)"
    echo "  -h, --help           Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0                          # Debug build"
    echo "  $0 -c Release               # Release build, left in DerivedData"
    echo "  $0 -c Release --install     # Release build, installed to $FINAL_APP_PATH"
    echo "  $0 --clean --open           # Clean Debug build, then open app"
}

die() {
    printf "${RED}%s${NC}\n" "$1" >&2
    exit 1
}

# Colours only on a terminal, never on GitHub.
if [ -t 1 ] && [ -z "${GITHUB_ACTIONS:-}" ]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    DIM='\033[2m'
    NC='\033[0m'
else
    RED=''
    GREEN=''
    YELLOW=''
    DIM=''
    NC=''
fi

# Parse arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -c|--configuration)
            CONFIGURATION="${2:-}"
            shift 2 || die "$1 needs a value"
            ;;
        -C|--clean)
            CLEAN=true
            shift
            ;;
        -i|--install)
            INSTALL=true
            shift
            ;;
        -o|--open)
            OPEN_APP=true
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        --derived-data)
            DERIVED_DATA="${2:-}"
            shift 2 || die "$1 needs a value"
            ;;
        --version)
            VERSION="${2:-}"
            shift 2 || die "$1 needs a value"
            ;;
        --build-number)
            BUILD_NUMBER="${2:-}"
            shift 2 || die "$1 needs a value"
            ;;
        --sign-identity)
            SIGN_IDENTITY="${2:-}"
            shift 2 || die "$1 needs a value"
            ;;
        --sign-keychain)
            SIGN_KEYCHAIN="${2:-}"
            shift 2 || die "$1 needs a value"
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf "${RED}Unknown option: %s${NC}\n" "$1" >&2
            usage
            exit 1
            ;;
    esac
done

# Validate configuration
if [[ "$CONFIGURATION" != "Debug" && "$CONFIGURATION" != "Release" ]]; then
    die "Invalid configuration: $CONFIGURATION (must be 'Debug' or 'Release')"
fi
if [ "$INSTALL" = true ] && [ "$CONFIGURATION" != "Release" ]; then
    die "--install installs Release builds only; add -c Release"
fi
if [ -n "$SIGN_IDENTITY" ] && [ "$CONFIGURATION" != "Release" ]; then
    die "--sign-identity signs Release builds only; add -c Release"
fi

if [ -n "${GITHUB_ACTIONS:-}" ]; then
    VERBOSE=true
fi

if [ -n "$DERIVED_DATA" ]; then
    mkdir -p "$DERIVED_DATA"
    DERIVED_DATA="$(cd "$DERIVED_DATA" && pwd)"
fi

cd "$PROJECT_DIR"

# Local builds show the latest release tag instead of the project's placeholder version.
VERSION="${VERSION#v}"
if [ -z "$VERSION" ]; then
    LATEST_TAG=$(git tag -l 'v[0-9]*' --sort=-v:refname 2>/dev/null | sed -n 1p || true)
    VERSION="${LATEST_TAG#v}"
fi

XCODEBUILD=(xcodebuild -project uttr.xcodeproj -scheme uttr)
if [ -n "$DERIVED_DATA" ]; then
    XCODEBUILD+=(-derivedDataPath "$DERIVED_DATA")
fi
CONFIG_ARGS=(-configuration "$CONFIGURATION" -destination 'platform=macOS,arch=arm64')

RESOLVE_ARGS=()
if [ -n "${GITHUB_ACTIONS:-}" ]; then
    RESOLVE_ARGS=(-onlyUsePackageVersionsFromResolvedFile)
fi

# Debug signs the whole app for local use. Xcode leaves Release unsigned so it
# never inherits a developer's identity; a named certificate signs it afterwards.
BUILD_SETTINGS=("UTTR_SPARKLE_PUBLIC_KEY=${UTTR_SPARKLE_PUBLIC_KEY:-}" CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO)
EXPECTED_ID="io.github.Rakk301.uttr"
if [ "$CONFIGURATION" = "Debug" ]; then
    BUILD_SETTINGS=(CODE_SIGNING_ALLOWED=YES UTTR_SPARKLE_PUBLIC_KEY=)
    EXPECTED_ID="io.github.Rakk301.uttr.debug"
fi
if [ -n "$VERSION" ]; then
    BUILD_SETTINGS+=(MARKETING_VERSION="$VERSION")
fi
if [ -n "$BUILD_NUMBER" ]; then
    BUILD_SETTINGS+=(CURRENT_PROJECT_VERSION="$BUILD_NUMBER")
fi

# The full log goes to the DerivedData folder. With Xcode's default folder it
# starts as a temporary file, moved once the folder is known.
TEMP_LOG=""
if [ -n "$DERIVED_DATA" ]; then
    LOG="$DERIVED_DATA/uttr-build.log"
    : >"$LOG"
else
    TEMP_LOG=$(mktemp "${TMPDIR:-/tmp}/uttr-build.XXXXXX")
    LOG="$TEMP_LOG"
fi
# Removes a temporary log on exit unless a failure message pointed at it.
KEEP_LOG=false
remove_temp_log() {
    if [ -n "$TEMP_LOG" ] && [ "$KEEP_LOG" = false ]; then
        rm -f "$TEMP_LOG"
    fi
}
trap remove_temp_log EXIT
SPINNER=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)

format_time() {
    local s=$1
    if [ "$s" -ge 60 ]; then
        printf '%dm%02ds' $((s / 60)) $((s % 60))
    else
        printf '%ds' "$s"
    fi
}

# Current target and files compiled, from xcodebuild's compile lines. Swift files
# appear one per line, or batched per target in whole-module builds.
build_progress() {
    tail -n +"$1" "$LOG" 2>/dev/null | awk -v q="'" '
        /^(SwiftCompile|CompileSwift|CompileC) / {
            i = index($0, "(in target " q)
            if (!i) next
            rest = substr($0, i + 12)
            target = substr(rest, 1, index(rest, q) - 1)
            if ($1 != "SwiftCompile") c[target]++
            else if ($4 == "Compiling\\") b[target] += gsub(/,\\ /, "&") + 1
            else if (substr($4, 1, 1) == "/") p[target]++
        }
        END {
            for (t in c) n += c[t]
            for (t in b) if (!(t in p) || b[t] > p[t]) n += b[t]
            for (t in p) if (!(t in b) || p[t] >= b[t]) n += p[t]
            if (n) printf " · %s · %d files compiled", target, n
        }' || true
}

# Runs one phase; its output goes to the log, or to the terminal too with --verbose.
run_phase() {
    local name=$1 start=$SECONDS rc=0 first_line frame=0 detail="" line width
    shift
    first_line=$(($(wc -l <"$LOG") + 1))

    if [ "$VERBOSE" = true ]; then
        printf "${YELLOW}==> %s${NC}\n" "$name"
        set +e
        "$@" 2>&1 | tee -a "$LOG"
        rc=${PIPESTATUS[0]}
        set -e
    else
        "$@" >>"$LOG" 2>&1 &
        local pid=$!
        # Background jobs ignore Ctrl-C, so pass it on.
        trap 'kill "$pid" 2>/dev/null; printf "\n"; exit 130' INT TERM
        if [ -t 1 ]; then
            width=${COLUMNS:-$(tput cols 2>/dev/null || echo 80)}
            while kill -0 "$pid" 2>/dev/null; do
                if [ "$name" = "Build" ] && [ $((frame % 5)) -eq 0 ]; then
                    detail=$(build_progress "$first_line")
                fi
                line=$(printf '%s %-18s %7s%s' "${SPINNER[frame % ${#SPINNER[@]}]}" "$name" \
                    "$(format_time $((SECONDS - start)))" "$detail")
                printf "\r\033[K${DIM}%s${NC}" "${line:0:$((width - 1))}"
                frame=$((frame + 1))
                sleep 0.2
            done
            printf "\r\033[K"
        fi
        wait "$pid" || rc=$?
        trap - INT TERM
    fi

    local elapsed
    elapsed=$(format_time $((SECONDS - start)))
    if [ "$rc" -eq 0 ]; then
        printf "${GREEN}✓${NC} %-18s %7s\n" "$name" "$elapsed"
        return 0
    fi

    printf "${RED}✗${NC} %-18s %7s\n" "$name" "$elapsed"
    KEEP_LOG=true
    if [ "$VERBOSE" = false ]; then
        tail -n +"$first_line" "$LOG" | grep 'error:' | awk '!seen[$0]++' | head -n 20 | sed 's/^/  /' || true
    fi
    echo "Full log: $LOG"
    exit "$rc"
}

# Reads one Info.plist value.
plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true
}

verify_app() {
    local app=$1 failed=false value
    value=$(plist_value "$app" CFBundleShortVersionString)
    if [ "$value" != "$EXPECTED_VERSION" ]; then
        echo "error: version is '$value', expected '$EXPECTED_VERSION'"
        failed=true
    fi
    if [ -n "$BUILD_NUMBER" ]; then
        value=$(plist_value "$app" CFBundleVersion)
        if [ "$value" != "$BUILD_NUMBER" ]; then
            echo "error: build number is '$value', expected '$BUILD_NUMBER'"
            failed=true
        fi
    fi
    value=$(plist_value "$app" CFBundleIdentifier)
    if [ "$value" != "$EXPECTED_ID" ]; then
        echo "error: bundle ID is '$value', expected '$EXPECTED_ID'"
        failed=true
    fi
    value=$(lipo -archs "$app/Contents/MacOS/$(plist_value "$app" CFBundleExecutable)" 2>/dev/null || true)
    if [ "$value" != "arm64" ]; then
        echo "error: architectures are '$value', expected 'arm64'"
        failed=true
    fi
    if [ -n "$SIGN_IDENTITY" ]; then
        if ! codesign --verify --deep --strict "$app" 2>&1; then
            failed=true
        fi
        value=$(codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => //p')
        if [[ "$value" != "identifier \"$EXPECTED_ID\" and "* ]] || [[ "$value" == *cdhash* ]]; then
            echo "error: designated requirement is '$value', expected the bundle ID and certificate"
            failed=true
        fi
    fi
    [ "$failed" = false ]
}

# Signs nested code first, then the app with its entitlements.
sign_app() {
    local app=$1 args=(--force --sign "$SIGN_IDENTITY") code
    if [ -n "$SIGN_KEYCHAIN" ]; then
        args+=(--keychain "$SIGN_KEYCHAIN")
    fi
    while IFS= read -r -d '' code; do
        codesign "${args[@]}" "$code" || return
    done < <(find "$app/Contents/Frameworks" -name '*.dylib' -print0 2>/dev/null)
    # Ship the notice from the exact package version being signed.
    cp "$DERIVED_DATA/SourcePackages/artifacts/sparkle/Sparkle/LICENSE" \
        "$app/Contents/Resources/Sparkle-LICENSE.txt" || return
    local framework="$app/Contents/Frameworks/Sparkle.framework"
    local version="$framework/Versions/Current"
    for code in "$version/Autoupdate" "$version/Updater.app" "$version"/XPCServices/*.xpc "$framework"; do
        codesign "${args[@]}" "$code" || return
    done
    codesign "${args[@]}" --entitlements "$ENTITLEMENTS" "$app"
}

# The target's MARKETING_VERSION for this configuration, read from the project file.
project_version() {
    local pbx=uttr.xcodeproj/project.pbxproj root target list config i=0
    root=$(plutil -extract rootObject raw -o - "$pbx" 2>/dev/null) || return 0
    target=$(plutil -extract "objects.$root.targets.0" raw -o - "$pbx" 2>/dev/null) || return 0
    list=$(plutil -extract "objects.$target.buildConfigurationList" raw -o - "$pbx" 2>/dev/null) || return 0
    while config=$(plutil -extract "objects.$list.buildConfigurations.$i" raw -o - "$pbx" 2>/dev/null); do
        if [ "$(plutil -extract "objects.$config.name" raw -o - "$pbx" 2>/dev/null)" = "$CONFIGURATION" ]; then
            plutil -extract "objects.$config.buildSettings.MARKETING_VERSION" raw -o - "$pbx" 2>/dev/null || true
            return 0
        fi
        i=$((i + 1))
    done
}

install_app() {
    rm -rf "$FINAL_APP_PATH" && cp -R "$APP_PATH" "$FINAL_APP_PATH"
}

if [ -n "$VERSION" ]; then
    VERSION_LABEL="v$VERSION"
else
    VERSION_LABEL="$(project_version)"
    VERSION_LABEL="${VERSION_LABEL:-unknown} (project)"
fi
printf "${GREEN}uttr${NC} · %s · %s\n" "$CONFIGURATION" "$VERSION_LABEL"

run_phase "Resolve packages" "${XCODEBUILD[@]}" -resolvePackageDependencies ${RESOLVE_ARGS[@]+"${RESOLVE_ARGS[@]}"}

# Find the built app and the DerivedData folder
if ! SETTINGS=$("${XCODEBUILD[@]}" "${CONFIG_ARGS[@]}" -showBuildSettings 2>>"$LOG"); then
    KEEP_LOG=true
    die "Could not read build settings. Full log: $LOG"
fi
setting() {
    sed -n "/^[[:space:]]*$1 = /{s///p;q;}" <<<"$SETTINGS"
}
BUILD_DIR=$(setting BUILT_PRODUCTS_DIR)
APP_PATH="$BUILD_DIR/$(setting FULL_PRODUCT_NAME)"
EXPECTED_VERSION="${VERSION:-$(setting MARKETING_VERSION)}"
ENTITLEMENTS="$PROJECT_DIR/$(setting CODE_SIGN_ENTITLEMENTS)"
if [ -n "$TEMP_LOG" ]; then
    DERIVED_DATA="$(setting BUILD_DIR)"
    DERIVED_DATA="${DERIVED_DATA%/Build/Products}"
    mkdir -p "$DERIVED_DATA"
    mv "$TEMP_LOG" "$DERIVED_DATA/uttr-build.log"
    LOG="$DERIVED_DATA/uttr-build.log"
    TEMP_LOG=""
fi

if [ "$CLEAN" = true ]; then
    run_phase "Clean" "${XCODEBUILD[@]}" "${CONFIG_ARGS[@]}" clean
fi
run_phase "Build" "${XCODEBUILD[@]}" "${CONFIG_ARGS[@]}" "${BUILD_SETTINGS[@]}" build
if [ -n "$SIGN_IDENTITY" ]; then
    run_phase "Sign" sign_app "$APP_PATH"
fi
run_phase "Verify" verify_app "$APP_PATH"

if [ "$INSTALL" = true ]; then
    run_phase "Install" install_app
    APP_PATH="$FINAL_APP_PATH"
fi
printf "App: ${YELLOW}%s${NC}\n" "$APP_PATH"

if [ "$OPEN_APP" = true ]; then
    open "$APP_PATH"
fi
