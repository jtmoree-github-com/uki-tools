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

cat >"$stub_dir/efibootmgr" <<'STUB'
#!/usr/bin/env bash
if [ "$#" -eq 0 ]; then
	cat <<'OUT'
BootCurrent: 0006
BootOrder: 0006,0005,0004
Boot0004* Kubuntu HD(1,GPT,aaaa,0x800,0x32000)/\EFI\ubuntu\shimx64.efi
Boot0005* Ubuntu vmlinuz-7.3.0-23-generic HD(1,GPT,aaaa,0x800,0x32000)/\EFI\different\vmlinuz-7.3.0-23-generic.efi
Boot0006* Ubuntu vmlinuz-7.3.0-9-generic HD(1,GPT,aaaa,0x800,0x32000)/\EFI\ubuntu\vmlinuz-7.3.0-9-generic.efi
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
	UKI_DISTRO_TOKEN="ubuntu" \
	UKI_DISTRO_NAME="Ubuntu" \
	UKI_BOOT_LABEL="Ubuntu" \
	UKI_EFI_DIR="/boot/efi/EFI/ubuntu" \
	sh "$SYNC_SCRIPT" --dry-run --disk /dev/fake --part 1 2>&1
)"

if ! printf '%s\n' "$output" | grep -Fq 'efibootmgr -o 0005,0006,0004'; then
	echo "FAIL: sync did not prioritize newest kernel with legacy efibootmgr output format" >&2
	printf '%s\n' "$output" >&2
	exit 1
fi

if printf '%s\n' "$output" | grep -Fq 'efibootmgr --create'; then
	echo "FAIL: legacy efibootmgr loader parsing prevented exact entry matching" >&2
	printf '%s\n' "$output" >&2
	exit 1
fi

if printf '%s\n' "$output" | grep -Fq 'efibootmgr -b'; then
	echo "FAIL: sync deleted a matching kernel label during legacy format reconciliation" >&2
	printf '%s\n' "$output" >&2
	exit 1
fi

echo "PASS: sync prioritizes newest kernel with legacy efibootmgr output format"
