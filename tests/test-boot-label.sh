#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SYNC_SCRIPT="$ROOT_DIR/uki-sync.sh"
ROLLING_SCRIPT="$ROOT_DIR/uki-rolling.sh"
KERNEL_PAIR_LIB="$ROOT_DIR/scripts/lib/kernel-pair.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

boot_dir="$tmp_dir/boot"
stub_dir="$tmp_dir/stubs"
mkdir -p "$boot_dir" "$stub_dir"

touch "$boot_dir/vmlinuz-7.3.0-test" "$boot_dir/initramfs-7.3.0-test.img"
touch "$tmp_dir/vmlinuz-test-kver" "$tmp_dir/initramfs-test-kver.img"

cat >"$stub_dir/efibootmgr" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$stub_dir/efibootmgr"

sync_output="$(
	PATH="$stub_dir:$PATH" \
	UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
	UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
	UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
	UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
	UKI_BOOT_LABEL="Kubuntu" \
	UKI_EFI_DIR="/boot/efi/EFI/ubuntu" \
	sh "$SYNC_SCRIPT" --dry-run --disk /dev/fake --part 1 2>&1
)"

rolling_output="$(
	UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
	UKI_BOOT_LABEL="Kubuntu" \
	UKI_EFI_DIR="/boot/efi/EFI/ubuntu" \
	sh "$ROLLING_SCRIPT" --dry-run --disk /dev/fake --part 1 \
	--kernel "$tmp_dir/vmlinuz-test-kver" \
	--initrd "$tmp_dir/initramfs-test-kver.img" 2>&1
)"

if ! printf '%s\n' "$sync_output" | grep -Fq 'label "Kubuntu vmlinuz-'; then
	echo "FAIL: sync did not use UKI_BOOT_LABEL for the boot label" >&2
	printf '%s\n' "$sync_output" >&2
	exit 1
fi

if ! printf '%s\n' "$rolling_output" | grep -Fq 'Checking EFI rolling entry: Kubuntu vmlinuz-'; then
	echo "FAIL: rolling did not use UKI_BOOT_LABEL for the boot label" >&2
	printf '%s\n' "$rolling_output" >&2
	exit 1
fi

echo "PASS: boot label override applies to sync and rolling entries"
