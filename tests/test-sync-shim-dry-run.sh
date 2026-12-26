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

kver="7.3.11-test"
kernel_path="$boot_dir/vmlinuz-$kver"
initrd_path="$boot_dir/initramfs-$kver.img"
touch "$kernel_path" "$initrd_path"

cat >"$stub_dir/efibootmgr" <<'STUB'
#!/usr/bin/env bash
if [ "$#" -eq 0 ]; then
	if [ "${EFI_MOCK_NO_SHIM:-0}" = "1" ]; then
		cat <<'OUT'
BootCurrent: 0002
BootOrder: 0002
Boot0002* Fedora Linux vmlinuz-old HD(1,GPT,bbbb,0x800,0x32000)/File(\EFI\fedora\vmlinuz-old.efi)
OUT
		exit 0
	fi
	cat <<'OUT'
BootCurrent: 0001
BootOrder: 0001,0002
Boot0001* Fedora Linux (shim) HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\fedora\shimx64.efi)
Boot0002* Fedora Linux vmlinuz-old HD(1,GPT,bbbb,0x800,0x32000)/File(\EFI\fedora\vmlinuz-old.efi)
OUT
	exit 0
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
	UKI_SHIM_LOADER_PATH="/boot/efi/EFI/fedora/shimx64.efi" \
	UKI_DISTRO_TOKEN="fedora" \
	UKI_DISTRO_NAME="Fedora Linux" \
	UKI_BOOT_LABEL="Fedora Linux" \
	UKI_EFI_DIR="/boot/efi/EFI/fedora" \
	sh "$SYNC_SCRIPT" --dry-run --disk /dev/fake --part 1 --include-shim 2>&1
)"

if printf '%s\n' "$output" | grep -Fq 'efibootmgr -b 0001 -B'; then
	echo "FAIL: sync attempted to delete shim entry" >&2
	exit 1
fi
if ! printf '%s\n' "$output" | grep -Fq 'efibootmgr -o 0002,0001'; then
	echo "FAIL: sync did not stage shim entry to the end of BootOrder" >&2
	exit 1
fi

output_default="$(
	PATH="$stub_dir:$PATH" \
	UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
	UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
	UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
	UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
	UKI_SHIM_LOADER_PATH="/boot/efi/EFI/fedora/shimx64.efi" \
	UKI_DISTRO_TOKEN="fedora" \
	UKI_DISTRO_NAME="Fedora Linux" \
	UKI_BOOT_LABEL="Fedora Linux" \
	UKI_EFI_DIR="/boot/efi/EFI/fedora" \
	sh "$SYNC_SCRIPT" --dry-run --disk /dev/fake --part 1 2>&1
)"

if printf '%s\n' "$output_default" | grep -Fq '(shim)'; then
	echo "FAIL: sync managed shim entry without --include-shim" >&2
	exit 1
fi

if printf '%s\n' "$output_default" | grep -Eq 'efibootmgr --create .*\\(shim\\)|efibootmgr -o .*0001'; then
	echo "FAIL: sync touched shim create/order without --include-shim" >&2
	exit 1
fi

output_no_shim="$(
	PATH="$stub_dir:$PATH" \
	EFI_MOCK_NO_SHIM=1 \
	UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
	UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
	UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
	UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
	UKI_SHIM_LOADER_PATH="/boot/efi/EFI/fedora/shimx64.efi" \
	UKI_DISTRO_TOKEN="fedora" \
	UKI_DISTRO_NAME="Fedora Linux" \
	UKI_BOOT_LABEL="Fedora Linux" \
	UKI_EFI_DIR="/boot/efi/EFI/fedora" \
	sh "$SYNC_SCRIPT" --dry-run --disk /dev/fake --part 1 --include-shim 2>&1
)"

if ! printf '%s\n' "$output_no_shim" | grep -Fq 'Fedora Linux (shim)'; then
	echo "FAIL: sync did not stage shim entry creation when shim entry was missing" >&2
	exit 1
fi

echo "PASS: sync dry-run preserves shim entries"
