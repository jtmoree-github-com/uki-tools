#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB_PATH="$ROOT_DIR/scripts/lib/kernel-pair.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

boot_dir="$tmp_dir/boot"
mkdir -p "$boot_dir"

touch "$boot_dir/vmlinuz-9.9.9-test"
touch "$boot_dir/initramfs-9.9.9-test.img"
touch "$boot_dir/vmlinuz-1.0.0-test"
touch "$boot_dir/initramfs-1.0.0-test.img"

# Newer mtime on lower lexical version to verify mtime ordering.
touch -d '2024-01-01 01:01:01 UTC' "$boot_dir/vmlinuz-9.9.9-test"
touch -d '2024-01-01 01:01:01 UTC' "$boot_dir/initramfs-9.9.9-test.img"
touch -d '2025-01-01 01:01:01 UTC' "$boot_dir/vmlinuz-1.0.0-test"
touch -d '2025-01-01 01:01:01 UTC' "$boot_dir/initramfs-1.0.0-test.img"

latest_pair="$(
	UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
	UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
	UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
	sh -c '. "$1"; uki_find_latest_pair' _ "$LIB_PATH"
)"

latest_kernel="$(printf '%s\n' "$latest_pair" | sed -n '1p')"
latest_initrd="$(printf '%s\n' "$latest_pair" | sed -n '2p')"

if [ "$latest_kernel" != "$boot_dir/vmlinuz-1.0.0-test" ]; then
	echo "FAIL: expected newest-mtime kernel, got: $latest_kernel" >&2
	exit 1
fi
if [ "$latest_initrd" != "$boot_dir/initramfs-1.0.0-test.img" ]; then
	echo "FAIL: expected matching initrd for newest kernel, got: $latest_initrd" >&2
	exit 1
fi

rm -f "$boot_dir/vmlinuz-9.9.9-test" "$boot_dir/initramfs-9.9.9-test.img" \
	"$boot_dir/vmlinuz-1.0.0-test" "$boot_dir/initramfs-1.0.0-test.img"

touch "$boot_dir/vmlinuz-0-rescue-test"
touch "$boot_dir/initramfs-0-rescue-test.img"

rescue_pair="$(
	UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
	UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
	UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
	sh -c '. "$1"; uki_find_latest_pair' _ "$LIB_PATH"
)"
rescue_kernel="$(printf '%s\n' "$rescue_pair" | sed -n '1p')"

if [ "$rescue_kernel" != "$boot_dir/vmlinuz-0-rescue-test" ]; then
	echo "FAIL: expected rescue fallback kernel, got: $rescue_kernel" >&2
	exit 1
fi

echo "PASS: kernel pair resolver tests"
