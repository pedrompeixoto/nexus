#!/bin/sh
# Build the macOS app for testing, then run its tests in three copies of the app
# at the same time. The scroll tests draw on the main thread one by one, so each
# half gets a copy of its own. Every other test, new ones too, runs in the third.
# On a small machine, such as a CI runner, that one goes first.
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

pids=""
trap 'kill $pids 2> /dev/null || true' INT TERM

start others "-skip-testing:$scroll" "-skip-testing:$selection"
others_pid=$!
pids="$others_pid"
# Some of these tests measure time. Three copies at once slow a machine with few
# cores down so much that they fail. Wait for the tests and not for xcodebuild,
# which can take 13 more seconds to finish.
if [ "$(sysctl -n hw.ncpu)" -lt 8 ]; then
    while kill -0 "$others_pid" 2> /dev/null && ! grep -qs 'Test run with' "$logs/others.log"; do
        sleep 0.2
    done
fi
start scroll "-only-testing:$scroll"
scroll_pid=$!
start selection "-only-testing:$selection"
selection_pid=$!
pids="$pids $scroll_pid $selection_pid"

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
