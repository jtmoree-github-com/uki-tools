#!/bin/sh
set -eu

signed_image=${UKI_SIGNED_IMAGE:-}
distro_name=Linux
if [ -r /etc/os-release ]; then
	. /etc/os-release
	[ -n "${NAME:-}" ] && distro_name=$NAME
fi

boot_label=${UKI_BOOT_LABEL:-UKI Direct}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
esp_mount=${UKI_ESP_MOUNT:-/boot/efi}
dry_run=0
include_shim=0
managed_entry_num=
shim_entry_num=
deleted_bootnums=
efi_state_cache=
efi_updated=0

build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}
shim_loader_path=${UKI_SHIM_LOADER_PATH:-}

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_ESP_MOUNT UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_SHIM_LOADER_PATH \
	UKI_KERNEL_CANDIDATES UKI_INITRD_CANDIDATES UKI_KERNEL_GLOBS UKI_KERNEL_PAIR_LIB
do
	eval "if [ \"\${$var+x}\" = x ]; then ${var}_OVERRIDE=\${$var}; ${var}_SET=1; else ${var}_SET=0; fi"
done

if [ -r /etc/default/uki-tools ]; then
	. /etc/default/uki-tools
fi

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_ESP_MOUNT UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_SHIM_LOADER_PATH \
	UKI_KERNEL_CANDIDATES UKI_INITRD_CANDIDATES UKI_KERNEL_GLOBS UKI_KERNEL_PAIR_LIB
do
	eval "if [ \"\${${var}_SET}\" -eq 1 ]; then $var=\${${var}_OVERRIDE}; fi"
done

boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
esp_mount=${UKI_ESP_MOUNT:-/boot/efi}
boot_label=${UKI_BOOT_LABEL:-$distro_name}
build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}
shim_loader_path=${UKI_SHIM_LOADER_PATH:-}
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

efi_path_lib=${UKI_EFI_PATH_LIB:-}
if [ -z "$efi_path_lib" ]; then
	for candidate in \
		"$script_dir/scripts/lib/efi-path.sh" \
		"/usr/libexec/uki-tools/efi-path.sh" \
		"$script_dir/../libexec/uki-tools/efi-path.sh"
	do
		if [ -r "$candidate" ]; then
			efi_path_lib=$candidate
			break
		fi
	done
fi
[ -r "$efi_path_lib" ] || { echo "error: EFI path resolver not found" >&2; exit 1; }
# shellcheck source=/dev/null
. "$efi_path_lib"

efi_dir=$(uki_resolve_efi_dir)
signed_image=${UKI_SIGNED_IMAGE:-$efi_dir/linux-signed.efi}

usage() {
	echo "usage: $0 [options]" >&2
	echo "options:" >&2
	echo "  --label=TEXT                 EFI boot entry label prefix (default: distro name)" >&2
	echo "  --disk=PATH                  EFI disk for boot entry (default resolved from /boot/efi)" >&2
	echo "  --part=NUM                   EFI partition number (default resolved from /boot/efi)" >&2
	echo "  --include-shim               Create/manage a '<label> (shim)' entry and keep it last" >&2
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
		"$esp_mount"/*)
			printf '%s' "${path#"$esp_mount"}" | sed 's#/#\\#g'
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

build_shim_label() {
	printf '%s (shim)\n' "$boot_label"
}

ensure_disk_part() {
	if [ -z "$boot_disk" ] || [ -z "$boot_part" ]; then
		if [ -z "$boot_disk" ] || [ -z "$boot_part" ]; then
			efi_source=$(findmnt -n -o SOURCE --target "$esp_mount" 2>/dev/null || true)
			if [ -z "$efi_source" ]; then
				efi_source=$(findmnt -rn -t vfat -o SOURCE,TARGET 2>/dev/null |
					awk -v target="$esp_mount" '$2 == target { print $1; exit }')
			fi
			if [ -z "$efi_source" ]; then
				efi_source=$(lsblk -nrpo NAME,MOUNTPOINTS 2>/dev/null |
					awk -v target="$esp_mount" '$2 == target { print $1; exit }')
			fi
			if [ -z "$efi_source" ]; then
				efi_source=$(awk -v target="$esp_mount" '
					$5 == target {
						for (i = 1; i <= NF; i++) {
							if ($i == "-") {
								print $(i + 2)
								exit
							}
						}
					}
				' /proc/self/mountinfo)
			fi
			if [ -z "$efi_source" ]; then
				efi_source=$(df --output=source "$esp_mount" 2>/dev/null | tail -1)
			fi
			if [ -n "$efi_source" ]; then
				efi_fstype=$(lsblk -npo FSTYPE "$efi_source" 2>/dev/null | sed '/^$/d' | sed -n '1p')
				if [ "$efi_fstype" != "vfat" ]; then
					efi_source=
				fi
			fi
			if [ -z "$efi_source" ]; then
				efi_source=$(lsblk -nrpo NAME,FSTYPE 2>/dev/null |
					awk '$2 == "vfat" { print $1 }')
				efi_source_count=$(printf '%s\n' "$efi_source" | sed '/^$/d' | wc -l)
				if [ "$efi_source_count" -ne 1 ]; then
					efi_source=
				fi
			fi
			if [ -n "$efi_source" ] && [ "$efi_source" != "overlay" ]; then
				case "$efi_source" in
					"/dev/"*)
						efi_source=${efi_source##*/}
						efi_source="/dev/$efi_source"
						;;
				esac
				if [ -z "$boot_disk" ]; then
					efi_disk=$(lsblk -npo PKNAME "$efi_source" 2>/dev/null | sed '/^$/d' | sed -n '1p')
					[ -n "$efi_disk" ] && boot_disk=$efi_disk
				fi
				if [ -z "$boot_part" ]; then
					efi_part=$(lsblk -npo PARTN "$efi_source" 2>/dev/null | sed '/^$/d' | sed -n '1p')
					[ -n "$efi_part" ] && boot_part=$efi_part
				fi
			fi
		fi
	fi
	case "$boot_part" in
		""|*[!0-9]*) echo "error: could not resolve EFI partition number for $esp_mount" >&2; exit 1 ;;
	esac
	case "$boot_disk" in
		/dev/*) ;;
		*) echo "error: could not resolve EFI disk for $esp_mount" >&2; exit 1 ;;
	esac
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
			} else {
				legacy_pos = index(line, ")/")
				if (legacy_pos > 0) {
					rest = substr(line, legacy_pos + 2)
					sub(/[[:space:]]+$/, "", rest)
					loader = rest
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
		if [ "$label" = "$entry_label" ]; then
			if [ "$exact_match" -eq 1 ]; then
				delete_boot_entry "$num"
			else
				exact_match=1
				managed_entry_num=$num
			fi
			continue
		fi
		if [ "$canon_loader" = "$entry_loader" ]; then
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
			if ! create_output=$(efibootmgr -c -d "$boot_disk" -p "$boot_part" -L "$entry_label" -l "$entry_loader" -u 2>&1); then
				echo "error: efibootmgr failed to create EFI entry '$entry_label' ($entry_loader)" >&2
				[ -n "$create_output" ] && printf '%s\n' "$create_output" >&2
				return 1
			fi
			efi_updated=1
			efi_state_cache=
			managed_entry_num=$(printf '%s\n' "$create_output" |
				awk '/^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]\*/ { num=substr($1,5,4) } END { print num }')
			if [ -z "$managed_entry_num" ]; then
				while IFS='|' read -r num existing_label existing_loader; do
					[ -n "$num" ] || continue
					canon_existing_loader=$(canonical_loader "$existing_loader")
					if [ "$existing_label" = "$entry_label" ] && [ "$canon_existing_loader" = "$entry_loader" ]; then
						managed_entry_num=$num
						break
					fi
				done <<EOF
$(list_boot_entries)
EOF
			fi
			if [ -z "$managed_entry_num" ]; then
				echo "error: EFI entry '$entry_label' was not found after efibootmgr --create" >&2
				return 1
			fi
		fi
	fi
}

find_shim_loader() {
	if [ -n "$shim_loader_path" ]; then
		case "$shim_loader_path" in
			"$esp_mount"/*)
				if [ "$dry_run" -eq 1 ] || [ -f "$shim_loader_path" ]; then
					loader_for_esp_path "$shim_loader_path"
					return 0
				fi
				;;
		esac
	fi

	for candidate in \
		"$efi_dir/shimx64.efi" \
		"$efi_dir/shimaa64.efi" \
		"$efi_dir/shim.efi"
	do
		[ -f "$candidate" ] || continue
		loader_for_esp_path "$candidate"
		return 0
	done
	return 1
}

create_shim_entry_if_missing() {
	shim_label=$1
	shim_loader=$2
	shim_loader=$(canonical_loader "$shim_loader")
	found=0
	shim_entry_num=

	while IFS='|' read -r num label loader; do
		[ -n "$num" ] || continue
		canon_loader=$(canonical_loader "$loader")
		if [ "$label" = "$shim_label" ] && [ "$canon_loader" = "$shim_loader" ]; then
			found=1
			shim_entry_num=$num
			break
		fi
	done <<EOF
$(list_boot_entries)
EOF

	if [ "$found" -eq 1 ]; then
		return 0
	fi

	if [ "$dry_run" -eq 1 ]; then
		efi_updated=1
		dry_run_log "efibootmgr --create --disk $boot_disk --part $boot_part --label \"$shim_label\" --loader \"$shim_loader\" --unicode"
	else
		echo "Creating EFI shim entry: $shim_label ($shim_loader)"
		if ! create_output=$(efibootmgr -c -d "$boot_disk" -p "$boot_part" -L "$shim_label" -l "$shim_loader" -u 2>&1); then
			echo "error: efibootmgr failed to create EFI shim entry '$shim_label' ($shim_loader)" >&2
			[ -n "$create_output" ] && printf '%s\n' "$create_output" >&2
			return 1
		fi
		efi_updated=1
		efi_state_cache=
		shim_entry_num=$(printf '%s\n' "$create_output" |
			awk '/^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]\*/ { num=substr($1,5,4) } END { print num }')
		if [ -z "$shim_entry_num" ]; then
			while IFS='|' read -r num existing_label existing_loader; do
				[ -n "$num" ] || continue
				canon_existing_loader=$(canonical_loader "$existing_loader")
				if [ "$existing_label" = "$shim_label" ] && [ "$canon_existing_loader" = "$shim_loader" ]; then
					shim_entry_num=$num
					break
				fi
			done <<EOF
$(list_boot_entries)
EOF
		fi
		if [ -z "$shim_entry_num" ]; then
			echo "error: EFI shim entry '$shim_label' was not found after efibootmgr --create" >&2
			return 1
		fi
	fi
}

set_entry_last_by_num() {
	target_num=$1
	[ -n "$target_num" ] || return 0
	case "$target_num" in
		[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f])
			;;
		*)
			return 0
			;;
	esac

	if [ -z "$efi_state_cache" ]; then
		efi_state_cache=$(efibootmgr 2>/dev/null)
	fi
	boot_order=$(printf '%s\n' "$efi_state_cache" | awk '/^BootOrder:/ { sub(/^[^:]*:[[:space:]]*/, ""); print }' | sed 's/[[:space:]]//g')
	[ -n "$boot_order" ] || return 0

	new_order=""
	target_seen=0
	old_ifs=$IFS
	IFS=,
	for num in $boot_order; do
		[ -n "$num" ] || continue
		if [ "$num" = "$target_num" ]; then
			target_seen=1
			continue
		fi
		if [ -z "$new_order" ]; then
			new_order=$num
		else
			new_order="$new_order,$num"
		fi
	done
	IFS=$old_ifs
	[ "$target_seen" -eq 1 ] || return 0
	if [ -z "$new_order" ]; then
		new_order=$target_num
	else
		new_order="$new_order,$target_num"
	fi

	if [ "$boot_order" = "$new_order" ]; then
		return 0
	fi

	if [ "$dry_run" -eq 1 ]; then
		efi_updated=1
		dry_run_log "efibootmgr -o $new_order"
	else
		efibootmgr -q -o "$new_order"
		efi_updated=1
		efi_state_cache=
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
		if [ -z "$priority_num" ] && [ "$label" = "$priority_label" ] && [ -n "$loader" ]; then
			loader_name=${loader##*\\}
			priority_name=${priority_loader##*\\}
			if [ "$loader_name" = "$priority_name" ]; then
				priority_num=$num
			fi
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
			efi_state_cache=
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
		--include-shim)
			include_shim=1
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

expected_paths=""
expected_labels=""
expected_priority_label=""
expected_priority_loader=""
priority_candidates=""

while IFS= read -r pair_kernel; do
	IFS= read -r pair_initrd || break
	kver=$(uki_kernel_to_kver "$pair_kernel" || true)
	[ -n "$kver" ] || continue
	sync_signed_path=$(build_sync_target "$pair_kernel" "$pair_initrd" "$kver")
	sync_loader=$(loader_for_esp_path "$sync_signed_path") || {
		echo "error: sync image must be under $esp_mount: $sync_signed_path" >&2
		exit 1
	}
	sync_loader=$(normalize_loader_path "$sync_loader")
	sync_label=$(build_mode_label "vmlinuz-$kver")
	create_entry_if_missing "$sync_label" "$sync_loader"
	expected_paths="$expected_paths
$sync_signed_path"
	expected_labels="$expected_labels
$sync_label"
	priority_candidates="$priority_candidates
$kver|$sync_label|$sync_loader"
done <<EOF
$all_pairs
EOF

while IFS='|' read -r candidate_kver candidate_label candidate_loader; do
	[ -n "$candidate_kver" ] || continue
	expected_priority_label=$candidate_label
	expected_priority_loader=$candidate_loader
	break
done <<EOF
$(printf '%s\n' "$priority_candidates" | sed '/^$/d' | sort -t'|' -k1,1Vr)
EOF

if [ -n "$expected_priority_label" ] && [ -n "$expected_priority_loader" ]; then
	set_entry_priority "$expected_priority_label" "$expected_priority_loader"
fi

if [ "$include_shim" -eq 1 ]; then
	shim_loader=$(find_shim_loader || true)
	if [ -n "$shim_loader" ]; then
		shim_loader=$(normalize_loader_path "$shim_loader")
		shim_label=$(build_shim_label)
		create_shim_entry_if_missing "$shim_label" "$shim_loader"
		set_entry_last_by_num "$shim_entry_num"
	fi
fi

canon_expected_labels=$(printf '%s\n' "$expected_labels" | sed '/^$/d')
canon_expected_paths=$(printf '%s\n' "$expected_paths" | sed '/^$/d')
efi_dir_loader_prefix=$(loader_for_esp_path "$efi_dir/vmlinuz-placeholder.efi" || true)
efi_dir_loader_prefix=$(canonical_loader "$efi_dir_loader_prefix")
efi_dir_loader_prefix=$(printf '%s' "$efi_dir_loader_prefix" | sed 's#\\[^\\]*$##')

while IFS='|' read -r num label loader; do
	[ -n "$num" ] || continue
	case "$label" in
		"$boot_label (shim)"*) continue ;;
		"$boot_label "*) ;;
		*) continue ;;
	esac
	canon_loader=$(canonical_loader "$loader")
	entry_loader_dir=$(printf '%s' "$canon_loader" | sed 's#\\[^\\]*$##')
	[ "$entry_loader_dir" = "$efi_dir_loader_prefix" ] || continue
	if ! printf '%s\n' "$canon_expected_labels" | grep -Fxq "$label"; then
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
