#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SYNC_SCRIPT="$ROOT_DIR/uki-sync.sh"
KERNEL_PAIR_LIB="$ROOT_DIR/scripts/lib/kernel-pair.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

boot_dir="$tmp_dir/boot"
stub_dir="$tmp_dir/stubs"
mkdir -p "$boot_dir" "$stub_dir"
touch "$boot_dir/vmlinuz-7.3.0-test" "$boot_dir/initramfs-7.3.0-test.img"

cat >"$stub_dir/efibootmgr" <<'STUB'
#!/bin/sh
if [ "$#" -eq 0 ]; then
	cat <<'OUT'
BootCurrent: 0001
BootOrder: 0001,0002
Boot0001* Ubuntu vmlinuz-7.3.0-old HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\ubuntu\vmlinuz-7.3.0-old.efi)
Boot0002* Ubuntu vmlinuz-7.3.0-test HD(1,GPT,bbbb,0x800,0x32000)/File(\EFI\lubuntu\vmlinuz-7.3.0-test.efi)
OUT
fi
exit 0
STUB
chmod +x "$stub_dir/efibootmgr"

output="$(
	PATH="$stub_dir:$PATH" \
	UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
	UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
	UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
	UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
	UKI_BOOT_LABEL="Ubuntu" \
	UKI_EFI_DIR="/boot/efi/EFI/ubuntu" \
	sh "$SYNC_SCRIPT" --dry-run --disk /dev/fake --part 1 2>&1
)"

if ! printf '%s\n' "$output" | grep -Fq 'efibootmgr -b 0001 -B'; then
	echo "FAIL: sync did not remove stale entry from its own EFI directory" >&2
	exit 1
fi
if printf '%s\n' "$output" | grep -Fq 'efibootmgr -b 0002 -B'; then
	echo "FAIL: sync deleted a different Ubuntu-family install" >&2
	exit 1
fi

echo "PASS: sync isolates stale-entry cleanup by EFI directory"
