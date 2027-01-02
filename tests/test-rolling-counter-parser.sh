#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROLLING_SCRIPT="$ROOT_DIR/uki-rolling.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

counter_kernel_name="vmlinuz-7.3.11-300.fc45.x86_64"

touch "$tmp_dir/$counter_kernel_name-20261226-071011.efi"
touch "$tmp_dir/$counter_kernel_name-20270101-120000.efi"
touch "$tmp_dir/$counter_kernel_name-2.efi"
touch "$tmp_dir/$counter_kernel_name-9.efi"

next_counter_marker_func="$(
	awk '
		/^next_counter_marker\(\) \{/ { in_fn=1 }
		in_fn { print }
		in_fn && /^}/ { exit }
	' "$ROLLING_SCRIPT"
)"

next_value="$(
	sh -c '
		'"$next_counter_marker_func"'
		next_counter_marker "$1" "$2"
	' _ "$tmp_dir" "$counter_kernel_name"
)"

if [ "$next_value" != "1" ]; then
	echo "FAIL: expected counter reset to 1 without existing -1 marker, got: $next_value" >&2
	exit 1
fi

touch "$tmp_dir/$counter_kernel_name-1.efi"
next_value_after_one="$(
	sh -c '
		'"$next_counter_marker_func"'
		next_counter_marker "$1" "$2"
	' _ "$tmp_dir" "$counter_kernel_name"
)"

if [ "$next_value_after_one" != "10" ]; then
	echo "FAIL: expected counter 10 when -1 marker exists, got: $next_value_after_one" >&2
	exit 1
fi

echo "PASS: rolling counter parser ignores timestamp markers"
