#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROLLING_SCRIPT="$ROOT_DIR/uki-rolling.sh"
KERNEL_PAIR_LIB="$ROOT_DIR/scripts/lib/kernel-pair.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

kernel_path="$tmp_dir/vmlinuz-test-kver"
initrd_path="$tmp_dir/initramfs-test-kver.img"
touch "$kernel_path" "$initrd_path"

run_rolling() {
	local mode="$1"
	UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
		sh "$ROLLING_SCRIPT" --dry-run --disk /dev/fake --part 1 \
		--kernel "$kernel_path" --initrd "$initrd_path" --marker-mode "$mode" 2>&1
}

counter_output="$(run_rolling counter)"
if ! printf '%s\n' "$counter_output" | grep -Eq 'vmlinuz-test-kver-1\.efi'; then
	echo "FAIL: counter mode did not produce marker 1" >&2
	exit 1
fi
if ! printf '%s\n' "$counter_output" | grep -Eq 'Checking EFI rolling entry: .* vmlinuz-test-kver 1'; then
	echo "FAIL: counter mode label did not include marker 1" >&2
	exit 1
fi

timestamp_output="$(run_rolling timestamp)"
if ! printf '%s\n' "$timestamp_output" | grep -Eq 'vmlinuz-test-kver-[0-9]{8}-[0-9]{6}\.efi'; then
	echo "FAIL: timestamp mode did not produce expected marker format" >&2
	exit 1
fi
if ! printf '%s\n' "$timestamp_output" | grep -Eq 'Checking EFI rolling entry: .* vmlinuz-test-kver [0-9]{8}-[0-9]{6}'; then
	echo "FAIL: timestamp mode label did not include timestamp marker" >&2
	exit 1
fi

set +e
invalid_output="$(
	UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
		sh "$ROLLING_SCRIPT" --dry-run --disk /dev/fake --part 1 \
		--kernel "$kernel_path" --initrd "$initrd_path" --marker-mode invalid 2>&1
)"
invalid_status=$?
set -e

if [ "$invalid_status" -eq 0 ]; then
	echo "FAIL: invalid marker mode unexpectedly succeeded" >&2
	exit 1
fi
if ! printf '%s\n' "$invalid_output" | grep -Fq 'invalid rolling marker mode'; then
	echo "FAIL: invalid marker mode did not return expected error" >&2
	exit 1
fi

echo "PASS: rolling dry-run marker mode tests"
