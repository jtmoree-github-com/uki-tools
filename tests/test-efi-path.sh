#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EFI_PATH_LIB="$ROOT_DIR/scripts/lib/efi-path.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

esp_dir="$tmp_dir/esp"
os_release="$tmp_dir/os-release"
mkdir -p "$esp_dir/EFI/ubuntu" "$esp_dir/EFI/Linux"

cat >"$os_release" <<'EOF'
NAME="Kubuntu"
ID=kubuntu
ID_LIKE="ubuntu debian"
EOF

resolved="$(
	UKI_ESP_MOUNT="$esp_dir" \
	UKI_OS_RELEASE_FILE="$os_release" \
	sh -c '. "$1"; uki_resolve_efi_dir' sh "$EFI_PATH_LIB"
)"
[ "$resolved" = "$esp_dir/EFI/ubuntu" ] || {
	echo "FAIL: Kubuntu did not resolve to the existing ubuntu directory: $resolved" >&2
	exit 1
}

mkdir "$esp_dir/EFI/UbuntuCase"
cat >"$os_release" <<'EOF'
ID=ubuntucase
EOF

resolved="$(
	UKI_ESP_MOUNT="$esp_dir" \
	UKI_OS_RELEASE_FILE="$os_release" \
	sh -c '. "$1"; uki_resolve_efi_dir' sh "$EFI_PATH_LIB"
)"
[ "$resolved" = "$esp_dir/EFI/UbuntuCase" ] || {
	echo "FAIL: existing EFI directory casing was not preserved: $resolved" >&2
	exit 1
}

cat >"$os_release" <<'EOF'
ID=fedora
ID_LIKE=debian
EOF

resolved="$(
	UKI_ESP_MOUNT="$esp_dir" \
	UKI_OS_RELEASE_FILE="$os_release" \
	sh -c '. "$1"; uki_resolve_efi_dir' sh "$EFI_PATH_LIB"
)"
[ "$resolved" = "$esp_dir/EFI/fedora" ] || {
	echo "FAIL: unmatched distro ID was not used: $resolved" >&2
	exit 1
}

resolved="$(
	UKI_ESP_MOUNT="$esp_dir" \
	UKI_OS_RELEASE_FILE="$os_release" \
	UKI_EFI_DIR="$esp_dir/EFI/custom" \
	sh -c '. "$1"; uki_resolve_efi_dir' sh "$EFI_PATH_LIB"
)"
[ "$resolved" = "$esp_dir/EFI/custom" ] || {
	echo "FAIL: explicit EFI directory override was not preserved: $resolved" >&2
	exit 1
}

echo "PASS: EFI directory auto-detection uses distro and parent matches"
