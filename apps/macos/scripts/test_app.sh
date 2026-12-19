#!/bin/sh
# Build the macOS app for testing, then run its tests in three copies of the app
# at the same time. The scroll tests draw on the main thread one by one, so each
# half gets a copy of its own. Every other test, new ones too, runs in the third.
#
#     apps/macos/scripts/test_app.sh

set -eu

cd "$(dirname "$0")/.."

logs="build/test-logs"
scroll="NexusTests/PullRequestsScrollTests"
selection="NexusTests/PullRequestsSelectionScrollTests"

xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
    -derivedDataPath build build-for-testing

rm -rf "$logs"
mkdir -p "$logs"

# start <name> <xcodebuild arguments>
start() {
    name=$1
    shift
    xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
        -derivedDataPath build -resultBundlePath "$logs/$name.xcresult" \
        test-without-building "$@" > "$logs/$name.log" 2>&1 &
}

start scroll "-only-testing:$scroll"
scroll_pid=$!
start selection "-only-testing:$selection"
selection_pid=$!
start others "-skip-testing:$scroll" "-skip-testing:$selection"
others_pid=$!
trap 'kill "$scroll_pid" "$selection_pid" "$others_pid" 2> /dev/null || true' INT TERM

failed=0
# finish <name> <pid>
finish() {
    status=0
    wait "$2" || status=$?
    # A suite that was renamed would run no tests here, and still succeed.
    if [ "$status" -eq 0 ] && ! grep -Eq 'Test run with [1-9][0-9]* tests? .*passed' "$logs/$1.log"; then
        echo "No tests ran." >> "$logs/$1.log"
        status=1
    fi
    if [ "$status" -ne 0 ]; then
        failed=1
        cat "$logs/$1.log"
        echo "FAILED: $1 (apps/macos/$logs/$1.log)" >&2
    else
        echo "$1: $(grep -E 'Test run with' "$logs/$1.log")"
    fi
}
finish scroll "$scroll_pid"
finish selection "$selection_pid"
finish others "$others_pid"
exit "$failed"
