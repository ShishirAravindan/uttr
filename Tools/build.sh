#!/bin/bash
set -euo pipefail

# Default values
CONFIGURATION="Release"
CLEAN=false
OPEN_APP=false
VERBOSE=false
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
FINAL_APP_PATH="/Applications/uttr.app"

usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Build uttr from source"
    echo ""
    echo "Options:"
    echo "  -c, --configuration  Build configuration: Debug or Release (default: Release)"
    echo "  -C, --clean          Clean build folder before building"
    echo "  -o, --open           Open app after successful build"
    echo "  -v, --verbose        Stream the full xcodebuild output"
    echo "  -h, --help           Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0                   # Release build"
    echo "  $0 -c Debug          # Debug build"
    echo "  $0 --clean --open    # Clean Release build, then open app"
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
        -o|--open)
            OPEN_APP=true
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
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

if [ -n "${GITHUB_ACTIONS:-}" ]; then
    VERBOSE=true
fi

cd "$PROJECT_DIR"

# Local builds show the latest release tag instead of the project's placeholder version.
LATEST_TAG=$(git tag -l 'v[0-9]*' --sort=-v:refname 2>/dev/null | sed -n 1p || true)
VERSION="${LATEST_TAG#v}"

XCODEBUILD=(xcodebuild -project uttr.xcodeproj -scheme uttr)
CONFIG_ARGS=(-configuration "$CONFIGURATION" -destination 'platform=macOS,arch=arm64')

# Debug signs the whole app for local use. Release keeps the distribution build's
# existing unsigned behavior; it must not inherit a developer's local identity.
BUILD_SETTINGS=(CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO)
if [ "$CONFIGURATION" = "Debug" ]; then
    BUILD_SETTINGS=(CODE_SIGNING_ALLOWED=YES)
fi
if [ -n "$VERSION" ]; then
    BUILD_SETTINGS+=(MARKETING_VERSION="$VERSION")
fi

# Output goes to a temporary log until the DerivedData folder is known.
TEMP_LOG=$(mktemp "${TMPDIR:-/tmp}/uttr-build.XXXXXX")
LOG="$TEMP_LOG"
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
                line=$(printf '%s %-18s %s%s' "${SPINNER[frame % ${#SPINNER[@]}]}" "$name" \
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

run_phase "Resolve packages" "${XCODEBUILD[@]}" -resolvePackageDependencies

# Find the built app and the DerivedData folder
if ! SETTINGS=$("${XCODEBUILD[@]}" "${CONFIG_ARGS[@]}" -showBuildSettings 2>>"$LOG"); then
    KEEP_LOG=true
    die "Could not read build settings. Full log: $LOG"
fi
setting() {
    printf '%s\n' "$SETTINGS" | sed -n "/^[[:space:]]*$1 = /{s///p;q;}"
}
BUILD_DIR=$(setting BUILT_PRODUCTS_DIR)
APP_PATH="$BUILD_DIR/$(setting FULL_PRODUCT_NAME)"
DERIVED_DATA="$(setting BUILD_DIR)"
DERIVED_DATA="${DERIVED_DATA%/Build/Products}"
mkdir -p "$DERIVED_DATA"
mv "$TEMP_LOG" "$DERIVED_DATA/uttr-build.log"
LOG="$DERIVED_DATA/uttr-build.log"
TEMP_LOG=""

if [ "$CLEAN" = true ]; then
    run_phase "Clean" "${XCODEBUILD[@]}" "${CONFIG_ARGS[@]}" clean
fi
run_phase "Build" "${XCODEBUILD[@]}" "${CONFIG_ARGS[@]}" "${BUILD_SETTINGS[@]}" build

# Debug builds run in-place — separate bundle ID avoids permission conflicts with /Applications/uttr.app
if [ "$CONFIGURATION" = "Release" ]; then
    run_phase "Install" install_app
    APP_PATH="$FINAL_APP_PATH"
fi
printf "App: ${YELLOW}%s${NC}\n" "$APP_PATH"

if [ "$OPEN_APP" = true ]; then
    open "$APP_PATH"
fi
