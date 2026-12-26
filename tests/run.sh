#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$ROOT_DIR/tests"

status=0
for test_script in "$TEST_DIR"/test-*.sh; do
	echo "==> $(basename "$test_script")"
	if ! "$test_script"; then
		status=1
	fi
done

exit "$status"
