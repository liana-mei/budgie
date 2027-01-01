#!/bin/bash
# Builds Budgie Dev into .build/dev, then runs every test and check. Independent parts run at the same time.
cd "$(dirname "$0")/.." || exit 1
logs=$(mktemp -d) || exit 1
trap 'rm -rf "$logs"' EXIT

build() { xcodebuild -project Budgie.xcodeproj -scheme "Budgie Dev" -derivedDataPath "$@"; }

# Runs a part and keeps its output and result.
part() {
    local name=$1; shift
    "$@" > "$logs/$name.log" 2>&1
    echo $? > "$logs/$name.result"
}

app_tests() {
    build .build/tests build-for-testing || return 1
    local bundle=.build/tests/Build/Products/Debug/BudgieTests.xctest store rest
    store=$(sed -nE 's/^.*class (LedgerStore[A-Za-z0-9_]*): XCTestCase.*/BudgieTests.\1/p' BudgieTests/*.swift CoreTests/*.swift | paste -sd, -)
    rest=$(sed -nE 's/^.*class ([A-Za-z0-9_]+): XCTestCase.*/BudgieTests.\1/p' BudgieTests/*.swift CoreTests/*.swift | grep -v LedgerStore | paste -sd, -)
    # The saving tests take about as long as the rest together.
    part store xcrun xctest -XCTest "$store" "$bundle" &
    part rest xcrun xctest -XCTest "$rest" "$bundle" &
    wait
}

part app build .build/dev build &
part tests app_tests &
part guard python3 tools/test_guard.py &
part project python3 tools/test_project.py &
wait

failed=0
for name in app tests store rest guard project; do
    result=$(cat "$logs/$name.result" 2>/dev/null || echo "not run")
    echo "$name: $([ "$result" = 0 ] && echo passed || echo "FAILED ($result)") $(grep -hE "Executed|^Ran " "$logs/$name.log" 2>/dev/null | tail -1 | xargs)"
    if [ "$result" != 0 ]; then
        failed=1
        grep -E "^/.*error:|Error:|^FAIL|\*\* .*FAILED" "$logs/$name.log" 2>/dev/null | grep -v CoreSimulator | sort -u | head -30
    fi
done

# A test class the lists above miss would be skipped without an error, so the number that ran must match the number written.
written=$(cat BudgieTests/*.swift CoreTests/*.swift | grep -cE '^ *(@?[A-Za-z]+ )*func test[A-Za-z0-9_]*\(')
ran=$(for name in store rest; do grep -hE "Executed [0-9]+ test" "$logs/$name.log" 2>/dev/null | tail -1; done | awk '{ total += $2 } END { print total + 0 }')
if [ "$written" != "$ran" ]; then
    echo "app tests: FAILED, because $ran ran out of $written"
    failed=1
fi
exit $failed
