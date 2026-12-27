#!/bin/sh

uki_normalize_efi_dir_name() {
	uki_dir_name=$1
	uki_dir_name=$(printf '%s' "$uki_dir_name" |
		tr '[:upper:]' '[:lower:]' |
		sed 's/[^a-z0-9._-]/-/g')
	case "$uki_dir_name" in
		""|.*) return 1 ;;
	esac
	printf '%s\n' "$uki_dir_name"
}

uki_os_release_value() {
	uki_os_release_file=${UKI_OS_RELEASE_FILE:-/etc/os-release}
	[ -r "$uki_os_release_file" ] || return 1

	uki_os_release_raw=$(sed -n "s/^$1=//p" "$uki_os_release_file" | sed -n '1p')
	case "$uki_os_release_raw" in
		\"*\") uki_os_release_raw=${uki_os_release_raw#\"}; uki_os_release_raw=${uki_os_release_raw%\"} ;;
		\'*\') uki_os_release_raw=${uki_os_release_raw#\'}; uki_os_release_raw=${uki_os_release_raw%\'} ;;
	esac
	printf '%s\n' "$uki_os_release_raw"
}

uki_existing_efi_dir_name() {
	uki_candidate=$(uki_normalize_efi_dir_name "$1") || return 1
	uki_esp_mount=${UKI_ESP_MOUNT:-/boot/efi}

	for uki_existing_dir in "$uki_esp_mount"/EFI/*; do
		[ -d "$uki_existing_dir" ] || continue
		uki_existing_name=${uki_existing_dir##*/}
		uki_existing_normalized=$(uki_normalize_efi_dir_name "$uki_existing_name" || true)
		if [ "$uki_existing_normalized" = "$uki_candidate" ]; then
			printf '%s\n' "$uki_existing_name"
			return 0
		fi
	done
	return 1
}

uki_resolve_efi_dir_name() {
	if [ -n "${UKI_DISTRO_TOKEN:-}" ]; then
		uki_distro_token=$(uki_normalize_efi_dir_name "$UKI_DISTRO_TOKEN") || {
			echo "error: invalid UKI_DISTRO_TOKEN: $UKI_DISTRO_TOKEN" >&2
			return 1
		}
		uki_existing_efi_dir_name "$uki_distro_token" || printf '%s\n' "$uki_distro_token"
		return 0
	fi

	uki_distro_id=$(uki_os_release_value ID || true)
	uki_distro_like=$(uki_os_release_value ID_LIKE || true)
	uki_distro_id_normalized=$(uki_normalize_efi_dir_name "$uki_distro_id" || true)
	[ -n "$uki_distro_id_normalized" ] || uki_distro_id_normalized=linux

	[ -n "$uki_distro_id" ] && uki_existing_efi_dir_name "$uki_distro_id" && return 0
	for uki_distro_like_id in $uki_distro_like; do
		uki_existing_efi_dir_name "$uki_distro_like_id" && return 0
	done

	printf '%s\n' "$uki_distro_id_normalized"
}

uki_resolve_efi_dir() {
	if [ -n "${UKI_EFI_DIR:-}" ]; then
		printf '%s\n' "$UKI_EFI_DIR"
		return 0
	fi

	uki_esp_mount=${UKI_ESP_MOUNT:-/boot/efi}
	uki_efi_dir_name=$(uki_resolve_efi_dir_name) || return 1
	printf '%s/EFI/%s\n' "${uki_esp_mount%/}" "$uki_efi_dir_name"
}
