#!/bin/zsh
set -euo pipefail
TASK_DIR="${0:A:h}"
TEST_BIN=$(mktemp -t usdcny-tests)
trap 'rm -f "$TEST_BIN"' EXIT
xcrun swiftc -parse-as-library "$TASK_DIR/Sources/Quote.swift" "$TASK_DIR/Tests/QuoteTests.swift" -o "$TEST_BIN"
"$TEST_BIN" "$@"
xcrun swiftc -parse-as-library "$TASK_DIR/Sources/Quote.swift" "$TASK_DIR/Sources/WidgetShared.swift" "$TASK_DIR/Tests/WidgetSharedTests.swift" -o "$TEST_BIN"
"$TEST_BIN"
xcrun swiftc -parse-as-library "$TASK_DIR/Sources/Quote.swift" "$TASK_DIR/Sources/Converter.swift" "$TASK_DIR/Tests/ConverterTests.swift" -o "$TEST_BIN"
"$TEST_BIN"
xcrun swiftc -parse-as-library "$TASK_DIR/Sources/WindowInteraction.swift" "$TASK_DIR/Tests/WindowInteractionTests.swift" -o "$TEST_BIN"
"$TEST_BIN"
xcrun swiftc -parse-as-library "$TASK_DIR/Sources/Quote.swift" "$TASK_DIR/Sources/TargetAlert.swift" "$TASK_DIR/Tests/TargetAlertTests.swift" -o "$TEST_BIN"
"$TEST_BIN"
xcrun swiftc -parse-as-library "$TASK_DIR/Sources/Quote.swift" "$TASK_DIR/Sources/History.swift" "$TASK_DIR/Tests/HistoryTests.swift" -o "$TEST_BIN"
"$TEST_BIN" "$@"
