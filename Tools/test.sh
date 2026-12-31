#!/bin/bash
set -euo pipefail

TESTS=(logger history cleanup local-cleanup clipboard selection speech speech-pipeline expressive-speech coordination update-feed release mark speech-model quick-controls keyboard)

# Prints the source or swiftc arguments for one test.
test_sources() {
    case $1 in
        release) echo -parse-as-library -DTESTING Tools/ReleaseTitle.swift Tools/Release.swift Tests/ReleaseTests.swift ;;
        update-feed) echo -parse-as-library -DTESTING Tools/ReleaseTitle.swift Tools/UpdateFeed.swift Tests/UpdateFeedTests.swift ;;
        logger)
            echo Swift/Logger.swift Tests/LoggerTests.swift ;;
        history)
            echo Swift/Logger.swift Swift/HistoryManager.swift Tests/HistoryTests.swift ;;
        cleanup)
            echo -parse-as-library Swift/Cleanup/TextCleanup.swift \
                Tests/CleanupEngineTests.swift ;;
        local-cleanup)
            echo -parse-as-library Swift/Logger.swift Swift/Cleanup/TextCleanup.swift Swift/Cleanup/LocalCleanupBackend.swift \
                Tests/LocalCleanupStub.swift Tests/LocalCleanupTests.swift ;;
        clipboard)
            echo Swift/ClipboardTransaction.swift Tests/ClipboardTests.swift ;;
        selection)
            echo Swift/Logger.swift Swift/ClipboardTransaction.swift Swift/Selection/SelectionReader.swift Tests/SelectionTests.swift ;;
        speech)
            echo -parse-as-library Swift/Logger.swift Swift/HistoryManager.swift Swift/ClipboardTransaction.swift Swift/Selection/SelectionReader.swift \
                Swift/Speech/SpeechCompletion.swift Swift/Speech/SpeechEngine.swift Swift/Speech/ReadAloud.swift Swift/Speech/SpeechChunks.swift \
                Tests/SpeechTests.swift ;;
        speech-pipeline)
            echo -parse-as-library Swift/Speech/SpeechCompletion.swift Swift/Speech/SpeechPipeline.swift \
                Tests/SpeechPipelineTests.swift ;;
        expressive-speech)
            echo -parse-as-library Swift/Speech/SpeechCompletion.swift Swift/Speech/SpeechPipeline.swift \
                Swift/Speech/SpeechModels.swift Swift/Speech/TTSModelHost.swift Swift/DirectorySize.swift Swift/Speech/VoiceModelFiles.swift Swift/Speech/SharedVoicePreparation.swift \
                Tests/ExpressiveSpeechTests.swift ;;
        speech-model)
            echo -parse-as-library Swift/Transcription/SpeechModelStatus.swift Swift/DirectorySize.swift \
                Tests/SpeechModelTests.swift ;;
        coordination)
            echo -parse-as-library Swift/Logger.swift Swift/Cleanup/TextCleanup.swift \
                Swift/Speech/SpeechCompletion.swift Swift/Coordination/ActionPolicy.swift Swift/Coordination/ActionCoordinator.swift \
                Tests/CoordinationTests.swift ;;
        quick-controls)
            echo -parse-as-library Swift/Logger.swift Swift/HistoryManager.swift Swift/QuickControls.swift \
                Tests/QuickControlsTests.swift ;;
        keyboard)
            echo -parse-as-library iOS/Shared/DictationSession.swift Tests/KeyboardTests.swift ;;
        mark)
            echo -parse-as-library Swift/Design/MarkGeometry.swift Swift/Design/MarkLayers.swift Swift/Design/MarkView.swift Tests/MarkTests.swift ;;
        *)
            return 1 ;;
    esac
}

run_test() {
    local name=$1 bin="$WORK/uttr-$1-tests"
    # shellcheck disable=SC2046
    swiftc $(test_sources "$name") -o "$bin" || return 1
    "$bin"
}

usage() {
    echo "Usage: $0 [--list] [TEST...]"
    echo ""
    echo "Runs the standalone tests under Tests/. With no TEST, runs all of them."
}

SELECTED=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --list)
            printf '%s\n' "${TESTS[@]}"
            exit 0
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            if ! test_sources "$1" >/dev/null; then
                echo "Unknown test: $1 (see --list)" >&2
                exit 2
            fi
            SELECTED+=("$1")
            shift
            ;;
    esac
done
if [ ${#SELECTED[@]} -eq 0 ]; then
    SELECTED=("${TESTS[@]}")
fi

cd "$(dirname "$0")/.."

WORK=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/uttr-tests.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

if [ -t 1 ]; then
    GREEN='\033[0;32m'
    RED='\033[0;31m'
    NC='\033[0m'
else
    GREEN=''
    RED=''
    NC=''
fi

FAILED=()
for name in "${SELECTED[@]}"; do
    start=$SECONDS
    if run_test "$name" >"$WORK/$name.log" 2>&1; then
        printf "${GREEN}PASS${NC} %-18s %4s\n" "$name" "$((SECONDS - start))s"
    else
        printf "${RED}FAIL${NC} %-18s %4s\n" "$name" "$((SECONDS - start))s"
        sed 's/^/    /' "$WORK/$name.log"
        FAILED+=("$name")
    fi
done

echo ""
if [ ${#FAILED[@]} -eq 0 ]; then
    echo "${#SELECTED[@]} passed"
else
    echo "$((${#SELECTED[@]} - ${#FAILED[@]})) passed, ${#FAILED[@]} failed: ${FAILED[*]}"
    exit 1
fi
