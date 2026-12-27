#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SYNC_SCRIPT="$ROOT_DIR/uki-sync.sh"
KERNEL_PAIR_LIB="$ROOT_DIR/scripts/lib/kernel-pair.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

boot_dir="$tmp_dir/boot"
esp_dir="$tmp_dir/esp"
stub_dir="$tmp_dir/stubs"
mkdir -p "$boot_dir" "$esp_dir/EFI/fedora" "$stub_dir"

for kver in 7.3.0-9-generic 7.3.0-23-generic; do
	touch "$boot_dir/vmlinuz-$kver" "$boot_dir/initramfs-$kver.img"
	touch "$esp_dir/EFI/fedora/vmlinuz-$kver.efi"
done
touch "$esp_dir/EFI/fedora/shimx64.efi"

key_path="$tmp_dir/MOK.key"
cert_path="$tmp_dir/MOK.crt"
touch "$key_path" "$cert_path"

boot_order_state="$tmp_dir/bootorder"
efibootmgr_log="$tmp_dir/efibootmgr.log"
printf '0001,0002,0003\n' >"$boot_order_state"

cat >"$stub_dir/efibootmgr" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail

order_file=${EFI_MOCK_ORDER_FILE:?}
log_file=${EFI_MOCK_LOG_FILE:?}
printf '%s\n' "$*" >>"$log_file"

if [ "$#" -eq 0 ]; then
	order="$(cat "$order_file")"
	cat <<OUT
BootCurrent: 0001
BootOrder: $order
Boot0001* Fedora Linux vmlinuz-7.3.0-9-generic HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\fedora\vmlinuz-7.3.0-9-generic.efi)
Boot0002* Fedora Linux vmlinuz-7.3.0-23-generic HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\fedora\vmlinuz-7.3.0-23-generic.efi)
Boot0003* Fedora Linux (shim) HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\fedora\shimx64.efi)
OUT
	exit 0
fi

while [ "$#" -gt 0 ]; do
	case "$1" in
		-o)
			shift
			printf '%s\n' "$1" >"$order_file"
			exit 0
			;;
	esac
	shift
done

exit 0
STUB
chmod +x "$stub_dir/efibootmgr"

cat >"$stub_dir/uki-build.sh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail

: "${UKI_SIGNED_IMAGE:?}"
: "${UKI_UNSIGNED_IMAGE:?}"
mkdir -p "$(dirname "$UKI_SIGNED_IMAGE")"
touch "$UKI_SIGNED_IMAGE" "$UKI_UNSIGNED_IMAGE"
exit 0
STUB
chmod +x "$stub_dir/uki-build.sh"

PATH="$stub_dir:$PATH" \
EFI_MOCK_ORDER_FILE="$boot_order_state" \
EFI_MOCK_LOG_FILE="$efibootmgr_log" \
UKI_BUILD_BIN="$stub_dir/uki-build.sh" \
MOK_KEY_PATH="$key_path" \
MOK_CERT_PATH="$cert_path" \
UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
UKI_SHIM_LOADER_PATH="$esp_dir/EFI/fedora/shimx64.efi" \
UKI_ESP_MOUNT="$esp_dir" \
UKI_DISTRO_TOKEN="fedora" \
UKI_DISTRO_NAME="Fedora Linux" \
UKI_BOOT_LABEL="Fedora Linux" \
UKI_EFI_DIR="$esp_dir/EFI/fedora" \
sh "$SYNC_SCRIPT" --disk /dev/fake --part 1 --include-shim >/dev/null 2>&1

final_order="$(cat "$boot_order_state")"
if [ "$final_order" != "0002,0001,0003" ]; then
	echo "FAIL: sync did not keep newest kernel first with shim enabled" >&2
	echo "BootOrder: $final_order" >&2
	cat "$efibootmgr_log" >&2
	exit 1
fi

order_updates="$(grep -Ec '(^| )-o ' "$efibootmgr_log" || true)"
if [ "$order_updates" -ne 1 ]; then
	echo "FAIL: sync rewrote BootOrder more than once" >&2
	cat "$efibootmgr_log" >&2
	exit 1
fi

echo "PASS: sync keeps newest kernel first when shim is included"
