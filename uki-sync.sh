#!/bin/sh
set -eu

signed_image=${UKI_SIGNED_IMAGE:-}
distro_token=linux
distro_name=Linux
if [ -r /etc/os-release ]; then
	. /etc/os-release
	if [ -n "${ID:-}" ]; then
		distro_token=$ID
	elif [ -n "${ID_LIKE:-}" ]; then
		set -- $ID_LIKE
		[ "$#" -gt 0 ] && distro_token=$1
	fi
	[ -n "${NAME:-}" ] && distro_name=$NAME
fi
distro_token=$(printf '%s' "$distro_token" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/-/g')
[ -n "$distro_token" ] || distro_token=linux

boot_label=${UKI_BOOT_LABEL:-UKI Direct}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
dry_run=0
managed_entry_num=
deleted_bootnums=
efi_state_cache=
efi_updated=0

build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_DISTRO_TOKEN UKI_DISTRO_NAME \
	UKI_KERNEL_CANDIDATES UKI_INITRD_CANDIDATES UKI_KERNEL_GLOBS UKI_KERNEL_PAIR_LIB
do
	eval "if [ \"\${$var+x}\" = x ]; then ${var}_OVERRIDE=\${$var}; ${var}_SET=1; else ${var}_SET=0; fi"
done

if [ -r /etc/default/uki-tools ]; then
	. /etc/default/uki-tools
fi

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_DISTRO_TOKEN UKI_DISTRO_NAME \
	UKI_KERNEL_CANDIDATES UKI_INITRD_CANDIDATES UKI_KERNEL_GLOBS UKI_KERNEL_PAIR_LIB
do
	eval "if [ \"\${${var}_SET}\" -eq 1 ]; then $var=\${${var}_OVERRIDE}; fi"
done

boot_label=${UKI_BOOT_LABEL:-$distro_name}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
distro_token=${UKI_DISTRO_TOKEN:-$distro_token}
distro_name=${UKI_DISTRO_NAME:-$distro_name}
distro_token=$(printf '%s' "$distro_token" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/-/g')
[ -n "$distro_token" ] || distro_token=linux
build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}
efi_dir=${UKI_EFI_DIR:-/boot/efi/EFI/$distro_token}
signed_image=${UKI_SIGNED_IMAGE:-$efi_dir/linux-signed.efi}

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
kernel_pair_lib=${UKI_KERNEL_PAIR_LIB:-}
if [ -z "$kernel_pair_lib" ]; then
	for candidate in \
		"$script_dir/scripts/lib/kernel-pair.sh" \
		"/usr/libexec/uki-tools/kernel-pair.sh" \
		"$script_dir/../libexec/uki-tools/kernel-pair.sh"
	do
		if [ -r "$candidate" ]; then
			kernel_pair_lib=$candidate
			break
		fi
	done
fi
[ -r "$kernel_pair_lib" ] || { echo "error: kernel pair resolver not found" >&2; exit 1; }
# shellcheck source=/dev/null
. "$kernel_pair_lib"

usage() {
	echo "usage: $0 [options]" >&2
	echo "options:" >&2
	echo "  --label=TEXT                 EFI boot entry label prefix (default: distro name)" >&2
	echo "  --disk=PATH                  EFI disk for boot entry (default resolved from /boot/efi)" >&2
	echo "  --part=NUM                   EFI partition number (default resolved from /boot/efi)" >&2
	echo "  --dry-run                    Show actions without changing files/NVRAM" >&2
	exit 1
}

dry_run_log() {
	printf 'DRY-RUN: %s\n' "$*"
}

normalize_loader_path() {
	path=$1
	path=$(printf '%s' "$path" | sed 's#/#\\#g')
	case "$path" in
		\\*) printf '%s\n' "$path" ;;
		*) printf '\\%s\n' "$path" ;;
	esac
}

canonical_loader() {
	printf '%s' "$1" | sed 's#^[\\/]*#\\#; s#/#\\#g'
}

loader_for_esp_path() {
	path=$1
	case "$path" in
		/boot/efi/*)
			printf '%s' "${path#/boot/efi}" | sed 's#/#\\#g'
			;;
		*)
			return 1
			;;
	esac
}

build_mode_label() {
	kernel_name=$1
	printf '%s %s\n' "$boot_label" "$kernel_name"
}

ensure_disk_part() {
	if [ -z "$boot_disk" ] || [ -z "$boot_part" ]; then
		df_out=$(df --output=source /boot/efi | tail -1)
		[ -n "$boot_disk" ] || boot_disk=/dev/$(lsblk -no PKNAME "$df_out")
		[ -n "$boot_part" ] || boot_part=$(lsblk -no PARTN "$df_out")
	fi
}

list_boot_entries() {
	if [ -z "$efi_state_cache" ]; then
		efi_state_cache=$(efibootmgr 2>/dev/null)
	fi
	printf '%s\n' "$efi_state_cache" | awk '
		/^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]/ {
			num = substr($1, 5, 4)
			line = $0
			sub(/^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][* ]*[ ]*/, "", line)
			label = line
			sub(/[[:space:]]+HD\(.*$/, "", label)
			loader = ""
			file_pos = index(line, "File(")
			if (file_pos > 0) {
				rest = substr(line, file_pos + 5)
				end_pos = index(rest, ")")
				if (end_pos > 0) {
					loader = substr(rest, 1, end_pos - 1)
				}
			}
			print num "|" label "|" loader
		}
	'
}

delete_boot_entry() {
	bootnum=$1
	if [ "$dry_run" -eq 1 ]; then
		efi_updated=1
		dry_run_log "efibootmgr -b $bootnum -B"
		if [ -z "$deleted_bootnums" ]; then
			deleted_bootnums=$bootnum
		else
			deleted_bootnums="$deleted_bootnums,$bootnum"
		fi
	else
		echo "Deleting EFI entry: Boot$bootnum"
		efibootmgr -q -b "$bootnum" -B
		efi_updated=1
		efi_state_cache=
	fi
}

create_entry_if_missing() {
	entry_label=$1
	entry_loader=$2
	entry_loader=$(canonical_loader "$entry_loader")
	managed_entry_num=
	exact_match=0

	while IFS='|' read -r num label loader; do
		[ -n "$num" ] || continue
		canon_loader=$(canonical_loader "$loader")
		if [ "$canon_loader" = "$entry_loader" ]; then
			if [ "$label" = "$entry_label" ]; then
				if [ "$exact_match" -eq 1 ]; then
					delete_boot_entry "$num"
				else
					exact_match=1
					managed_entry_num=$num
				fi
			else
				delete_boot_entry "$num"
			fi
		elif [ "$label" = "$entry_label" ]; then
			delete_boot_entry "$num"
		fi
	done <<EOF
$(list_boot_entries)
EOF

	if [ "$exact_match" -ne 1 ]; then
		if [ "$dry_run" -eq 1 ]; then
			efi_updated=1
			dry_run_log "efibootmgr --create --disk $boot_disk --part $boot_part --label \"$entry_label\" --loader \"$entry_loader\" --unicode"
		else
			create_output=$(efibootmgr -c -d "$boot_disk" -p "$boot_part" -L "$entry_label" -l "$entry_loader" -u 2>&1)
			efi_updated=1
			efi_state_cache=
			managed_entry_num=$(printf '%s\n' "$create_output" |
				awk '/^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]\*/ { num=substr($1,5,4) } END { print num }')
		fi
	fi
}

set_entry_priority() {
	priority_label=$1
	priority_loader=$2
	priority_num=
	canon_priority=$(canonical_loader "$priority_loader")

	while IFS='|' read -r num label loader; do
		[ -n "$num" ] || continue
		if [ "$dry_run" -eq 1 ]; then
			case ",$deleted_bootnums," in
				*",$num,"*) continue ;;
			esac
		fi
		canon_loader=$(canonical_loader "$loader")
		if [ -z "$priority_num" ] && [ "$label" = "$priority_label" ] && [ "$canon_loader" = "$canon_priority" ]; then
			priority_num=$num
		fi
	done <<EOF
$(list_boot_entries)
EOF

	[ -n "$priority_num" ] || return 0

	if [ -z "$efi_state_cache" ]; then
		efi_state_cache=$(efibootmgr 2>/dev/null)
	fi
	boot_order=$(printf '%s\n' "$efi_state_cache" | awk '/^BootOrder:/ { sub(/^[^:]*:[[:space:]]*/, ""); print }' | sed 's/[[:space:]]//g')

	new_order=$priority_num
	old_ifs=$IFS
	IFS=,
	for num in $boot_order; do
		if [ -n "$num" ] && [ "$num" != "$priority_num" ]; then
			new_order="$new_order,$num"
		fi
	done
	IFS=$old_ifs

	if [ "$dry_run" -eq 1 ]; then
		efi_updated=1
		dry_run_log "efibootmgr -o $new_order"
	else
		if [ "$boot_order" != "$new_order" ]; then
			efibootmgr -q -o "$new_order"
			efi_updated=1
		fi
	fi
}

report_efi_status() {
	if [ "$dry_run" -eq 1 ]; then
		if [ "$efi_updated" -eq 1 ]; then
			echo "EFI: would be updated"
		else
			echo "EFI: unchanged; no changes would be applied"
		fi
	elif [ "$efi_updated" -eq 1 ]; then
		echo "EFI: updated"
	else
		echo "EFI: unchanged"
	fi
}

build_sync_target() {
	kernel_path=$1
	initrd_path=$2
	kver=$3
	signed="$efi_dir/vmlinuz-$kver.efi"
	unsigned="$efi_dir/vmlinuz-$kver-unsigned.efi"

	if [ "$allow_emergency_shell" -eq 1 ]; then
		if [ "$dry_run" -eq 1 ]; then
			dry_run_log "UKI_SIGNED_IMAGE=$signed UKI_UNSIGNED_IMAGE=$unsigned $build_bin --allow-emergency-shell --lockdown=$lockdown_mode $kernel_path $initrd_path $default_key $default_cert" >&2
		else
			UKI_SIGNED_IMAGE="$signed" UKI_UNSIGNED_IMAGE="$unsigned" \
				"$build_bin" --allow-emergency-shell --lockdown="$lockdown_mode" \
				"$kernel_path" "$initrd_path" "$default_key" "$default_cert"
		fi
	else
		if [ "$dry_run" -eq 1 ]; then
			dry_run_log "UKI_SIGNED_IMAGE=$signed UKI_UNSIGNED_IMAGE=$unsigned $build_bin --disable-emergency-shell --lockdown=$lockdown_mode $kernel_path $initrd_path $default_key $default_cert" >&2
		else
			UKI_SIGNED_IMAGE="$signed" UKI_UNSIGNED_IMAGE="$unsigned" \
				"$build_bin" --disable-emergency-shell --lockdown="$lockdown_mode" \
				"$kernel_path" "$initrd_path" "$default_key" "$default_cert"
		fi
	fi
	if [ "$dry_run" -ne 1 ] && [ -f "$signed" ]; then
		rm -f "$unsigned"
	fi
	printf '%s\n' "$signed"
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--label=*)
			boot_label=${1#--label=}
			shift
			;;
		--label)
			[ "$#" -ge 2 ] || usage
			boot_label=$2
			shift 2
			;;
		--disk=*)
			boot_disk=${1#--disk=}
			shift
			;;
		--disk)
			[ "$#" -ge 2 ] || usage
			boot_disk=$2
			shift 2
			;;
		--part=*)
			boot_part=${1#--part=}
			shift
			;;
		--part)
			[ "$#" -ge 2 ] || usage
			boot_part=$2
			shift 2
			;;
		--dry-run)
			dry_run=1
			shift
			;;
		*)
			echo "error: unknown argument: $1" >&2
			usage
			;;
	esac
done

ensure_disk_part

if [ "$dry_run" -ne 1 ]; then
	[ -x "$build_bin" ] || { echo "error: UKI build script not found: $build_bin" >&2; exit 1; }
	[ -f "$default_key" ] || { echo "error: signing key missing: $default_key" >&2; exit 1; }
	[ -f "$default_cert" ] || { echo "error: signing cert missing: $default_cert" >&2; exit 1; }
fi

all_pairs=$(uki_list_all_pairs || true)
[ -n "$all_pairs" ] || { echo "error: could not resolve any kernel/initrd pairs" >&2; exit 1; }

default_pair=$(uki_find_default_pair || true)
default_kernel=$(printf '%s\n' "$default_pair" | sed -n '1p')

expected_paths=""
expected_loaders=""
expected_priority_label=""
expected_priority_loader=""

while IFS= read -r pair_kernel; do
	IFS= read -r pair_initrd || break
	kver=$(uki_kernel_to_kver "$pair_kernel" || true)
	[ -n "$kver" ] || continue
	signed_path=$(build_sync_target "$pair_kernel" "$pair_initrd" "$kver")
	loader=$(loader_for_esp_path "$signed_path") || {
		echo "error: sync image must be under /boot/efi: $signed_path" >&2
		exit 1
	}
	loader=$(normalize_loader_path "$loader")
	label=$(build_mode_label "vmlinuz-$kver")
	create_entry_if_missing "$label" "$loader"
	expected_paths="$expected_paths
$signed_path"
	expected_loaders="$expected_loaders
$(canonical_loader "$loader")"
	if [ -z "$expected_priority_label" ] || [ "$pair_kernel" = "$default_kernel" ]; then
		expected_priority_label=$label
		expected_priority_loader=$loader
	fi
done <<EOF
$all_pairs
EOF

if [ -n "$expected_priority_label" ] && [ -n "$expected_priority_loader" ]; then
	set_entry_priority "$expected_priority_label" "$expected_priority_loader"
fi

canon_expected_loaders=$(printf '%s\n' "$expected_loaders" | sed '/^$/d')
canon_expected_paths=$(printf '%s\n' "$expected_paths" | sed '/^$/d')

while IFS='|' read -r num label loader; do
	[ -n "$num" ] || continue
	case "$label" in
		"$boot_label "*) ;;
		*) continue ;;
	esac
	canon_loader=$(canonical_loader "$loader")
	if ! printf '%s\n' "$canon_expected_loaders" | grep -Fxq "$canon_loader"; then
		delete_boot_entry "$num"
	fi
done <<EOF
$(list_boot_entries)
EOF

for file in "$efi_dir"/vmlinuz-*.efi; do
	[ -e "$file" ] || continue
	case "$file" in
		*-unsigned.efi) continue ;;
	esac
	if ! printf '%s\n' "$canon_expected_paths" | grep -Fxq "$file"; then
		if [ "$dry_run" -eq 1 ]; then
			dry_run_log "rm -f $file"
			efi_updated=1
		else
			rm -f "$file"
			efi_updated=1
		fi
	fi
done

report_efi_status
echo "UKI sync complete"
