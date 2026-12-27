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

for kver in 7.3.0-9-generic 7.3.0-23-generic; do
	touch "$boot_dir/vmlinuz-$kver" "$boot_dir/initramfs-$kver.img"
done
# Simulate copied package timestamps: the newer kernel version is older by mtime.
touch -d '2026-01-02 01:01:01 UTC' "$boot_dir/vmlinuz-7.3.0-9-generic"
touch -d '2026-01-01 01:01:01 UTC' "$boot_dir/vmlinuz-7.3.0-23-generic"

cat >"$stub_dir/efibootmgr" <<'STUB'
#!/usr/bin/env bash
if [ "$#" -eq 0 ]; then
	cat <<'OUT'
BootCurrent: 0001
BootOrder: 0001,0002
Boot0001* Fedora Linux vmlinuz-7.3.0-9-generic HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\fedora\vmlinuz-7.3.0-9-generic.efi)
Boot0002* Fedora Linux vmlinuz-7.3.0-23-generic HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\fedora\vmlinuz-7.3.0-23-generic.efi)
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
	UKI_DISTRO_TOKEN="fedora" \
	UKI_DISTRO_NAME="Fedora Linux" \
	UKI_BOOT_LABEL="Fedora Linux" \
	UKI_EFI_DIR="/boot/efi/EFI/fedora" \
	sh "$SYNC_SCRIPT" --dry-run --disk /dev/fake --part 1 2>&1
)"

if ! printf '%s\n' "$output" | grep -Fq 'efibootmgr -o 0002,0001'; then
	echo "FAIL: sync did not prioritize newest kernel version" >&2
	printf '%s\n' "$output" >&2
	exit 1
fi

echo "PASS: sync prioritizes newest kernel version over copied mtimes"
