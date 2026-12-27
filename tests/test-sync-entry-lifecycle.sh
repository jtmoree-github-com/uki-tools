#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SYNC_SCRIPT="$ROOT_DIR/uki-sync.sh"
KERNEL_PAIR_LIB="$ROOT_DIR/scripts/lib/kernel-pair.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

boot_dir="$tmp_dir/boot"
efi_dir="$tmp_dir/efi/EFI/ubuntu"
stub_dir="$tmp_dir/stubs"
state_file="$tmp_dir/efi-state"
mkdir -p "$boot_dir" "$efi_dir" "$stub_dir"
touch "$efi_dir/shimx64.efi"
touch "$boot_dir/vmlinuz-7.3.0-9-generic" "$boot_dir/initramfs-7.3.0-9-generic.img"
touch "$boot_dir/vmlinuz-7.3.0-23-generic" "$boot_dir/initramfs-7.3.0-23-generic.img"
touch "$tmp_dir/key" "$tmp_dir/cert"

cat >"$stub_dir/uki-build" <<'STUB'
#!/usr/bin/env bash
set -e
touch "$UKI_SIGNED_IMAGE"
STUB
chmod +x "$stub_dir/uki-build"

cat >"$stub_dir/efibootmgr" <<'STUB'
#!/usr/bin/env bash
set -e
state=${EFI_MOCK_STATE:?}
if [ "$#" -eq 0 ]; then
	cat "$state"
	exit 0
fi
if [ "$1" = "-c" ]; then
	if [ "${EFI_MOCK_CREATE_FAIL:-0}" = "1" ]; then
		echo "mock efibootmgr create failure" >&2
		exit 5
	fi
	shift
	label=
	loader=
	while [ "$#" -gt 0 ]; do
		case "$1" in
			-L) label=$2; shift 2 ;;
			-l) loader=$2; shift 2 ;;
			*) shift ;;
		esac
	done
	num=0005
	[ ! -f "$state.next" ] || num=$(cat "$state.next")
	printf '%04X\n' "$((16#$num + 1))" >"$state.next"
	printf 'Boot%s* %s HD(1,GPT,aaaa,0x800,0x32000)/File(%s)\n' "$num" "$label" "$loader" >>"$state"
	printf 'Boot%s* %s HD(1,GPT,aaaa,0x800,0x32000)/File(%s)\n' "$num" "$label" "$loader"
	exit 0
fi
if [ "$1" = "-q" ] && [ "$2" = "-b" ]; then
	num=$3
	sed -i "/^Boot${num}[* ]/d" "$state"
fi
exit 0
STUB
chmod +x "$stub_dir/efibootmgr"

cat >"$state_file" <<'EOF'
BootCurrent: 0004
BootOrder: 0004
Boot0004* Kubuntu HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\ubuntu\shimx64.efi)
EOF

run_sync() {
	EFI_MOCK_STATE="$state_file" \
	PATH="$stub_dir:$PATH" \
	UKI_BUILD_BIN="$stub_dir/uki-build" \
	UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
	UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
	UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
	UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
	UKI_DISTRO_TOKEN="ubuntu" \
	UKI_DISTRO_NAME="Ubuntu" \
	UKI_BOOT_LABEL="Ubuntu" \
	UKI_ESP_MOUNT="$tmp_dir/efi" \
	UKI_EFI_DIR="$efi_dir" \
	MOK_KEY_PATH="$tmp_dir/key" \
	MOK_CERT_PATH="$tmp_dir/cert" \
	sh "$SYNC_SCRIPT" --disk /dev/fake --part 1 "$@"
}

run_sync
run_sync --include-shim

for kver in 7.3.0-9-generic 7.3.0-23-generic; do
	grep -Fq "Ubuntu vmlinuz-$kver" "$state_file" || {
		echo "FAIL: sync removed or never created entry for $kver" >&2
		cat "$state_file" >&2
		exit 1
	}
done
grep -Fq "Ubuntu (shim)" "$state_file" || {
	echo "FAIL: sync did not preserve shim entry" >&2
	cat "$state_file" >&2
	exit 1
}

set +e
cat >"$state_file" <<'EOF'
BootCurrent: 0004
BootOrder: 0004
Boot0004* Kubuntu HD(1,GPT,aaaa,0x800,0x32000)/File(\EFI\ubuntu\shimx64.efi)
EOF
EFI_MOCK_STATE="$state_file" \
EFI_MOCK_CREATE_FAIL=1 \
PATH="$stub_dir:$PATH" \
UKI_BUILD_BIN="$stub_dir/uki-build" \
UKI_KERNEL_PAIR_LIB="$KERNEL_PAIR_LIB" \
UKI_KERNEL_CANDIDATES="$boot_dir/vmlinuz-__KVER__" \
UKI_INITRD_CANDIDATES="$boot_dir/initramfs-__KVER__.img" \
UKI_KERNEL_GLOBS="$boot_dir/vmlinuz-*" \
UKI_DISTRO_TOKEN="ubuntu" \
UKI_DISTRO_NAME="Ubuntu" \
UKI_BOOT_LABEL="Ubuntu" \
UKI_ESP_MOUNT="$tmp_dir/efi" \
UKI_EFI_DIR="$efi_dir" \
MOK_KEY_PATH="$tmp_dir/key" \
MOK_CERT_PATH="$tmp_dir/cert" \
sh "$SYNC_SCRIPT" --disk /dev/fake --part 1 >/tmp/sync-create-failure.out 2>&1
failure_status=$?
set -e

if [ "$failure_status" -eq 0 ]; then
	echo "FAIL: sync ignored efibootmgr create failure" >&2
	exit 1
fi
grep -Fq "mock efibootmgr create failure" /tmp/sync-create-failure.out || {
	echo "FAIL: sync did not report efibootmgr create failure" >&2
	cat /tmp/sync-create-failure.out >&2
	exit 1
}

echo "PASS: sync preserves kernel entries with and without shim"
