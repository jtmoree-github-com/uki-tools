#!/bin/sh
set -eu

signed_image=${UKI_SIGNED_IMAGE:-}
signed_image_explicit=0
if [ "${UKI_SIGNED_IMAGE+x}" = x ]; then
	signed_image_explicit=1
fi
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
loader_path=${UKI_BOOT_LOADER_PATH:-}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
dry_run=0
managed_entry_num=
deleted_bootnums=
efi_state_cache=
efi_updated=0
source_kver=${UKI_SOURCE_KVER:-}
source_kernel=${UKI_SOURCE_KERNEL:-}
source_initrd=${UKI_SOURCE_INITRD:-}

build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}

rolling_keep_count=${UKI_ROLLING_KEEP_COUNT:-}
rolling_marker_mode=${UKI_ROLLING_MARKER_MODE:-counter}

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_LOADER_PATH UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_DISTRO_TOKEN UKI_DISTRO_NAME \
	UKI_SOURCE_KVER UKI_SOURCE_KERNEL UKI_SOURCE_INITRD \
	UKI_ROLLING_KEEP_COUNT UKI_ROLLING_MARKER_MODE \
	UKI_KERNEL_CANDIDATES UKI_INITRD_CANDIDATES UKI_KERNEL_GLOBS UKI_KERNEL_PAIR_LIB
do
	eval "if [ \"\${$var+x}\" = x ]; then ${var}_OVERRIDE=\${$var}; ${var}_SET=1; else ${var}_SET=0; fi"
done

if [ -r /etc/default/uki-tools ]; then
	. /etc/default/uki-tools
fi
if [ "${UKI_SIGNED_IMAGE+x}" = x ]; then
	signed_image_explicit=1
fi

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_LOADER_PATH UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_DISTRO_TOKEN UKI_DISTRO_NAME \
	UKI_SOURCE_KVER UKI_SOURCE_KERNEL UKI_SOURCE_INITRD \
	UKI_ROLLING_KEEP_COUNT UKI_ROLLING_MARKER_MODE \
	UKI_KERNEL_CANDIDATES UKI_INITRD_CANDIDATES UKI_KERNEL_GLOBS UKI_KERNEL_PAIR_LIB
do
	eval "if [ \"\${${var}_SET}\" -eq 1 ]; then $var=\${${var}_OVERRIDE}; fi"
done

signed_image=${UKI_SIGNED_IMAGE:-}
boot_label=${UKI_BOOT_LABEL:-$distro_name}
loader_path=${UKI_BOOT_LOADER_PATH:-}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
distro_token=${UKI_DISTRO_TOKEN:-$distro_token}
distro_name=${UKI_DISTRO_NAME:-$distro_name}
distro_token=$(printf '%s' "$distro_token" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/-/g')
[ -n "$distro_token" ] || distro_token=linux
source_kver=${UKI_SOURCE_KVER:-}
source_kernel=${UKI_SOURCE_KERNEL:-}
source_initrd=${UKI_SOURCE_INITRD:-}
build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}
rolling_keep_count=${UKI_ROLLING_KEEP_COUNT:-}
rolling_marker_mode=${UKI_ROLLING_MARKER_MODE:-counter}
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
	echo "  --signed-image=PATH          Signed UKI image path (default: \$UKI_EFI_DIR/<kernel-name>.efi)" >&2
	echo "  --label=TEXT                 EFI boot entry label prefix (default: distro name)" >&2
	echo "  --loader-path=PATH           EFI loader path (default derived from signed image)" >&2
	echo "  --disk=PATH                  EFI disk for boot entry (default resolved from /boot/efi)" >&2
	echo "  --part=NUM                   EFI partition number (default resolved from /boot/efi)" >&2
	echo "  --kernel=PATH                Build kernel override for this run" >&2
	echo "  --initrd=PATH                Build initrd override for this run" >&2
	echo "  --kver=VERSION               Build kernel version hint for this run" >&2
	echo "  --keep-count=N               Rolling mode keep count (default: unset = no cleanup)" >&2
	echo "  --marker-mode=MODE           Rolling marker mode: timestamp or counter (default: counter)" >&2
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

build_mode_label() {
	kernel_name=$1
	label="$boot_label $kernel_name"
	if [ "${2:-}" != "" ]; then
		label="$label $2"
	fi
	printf '%s\n' "$label"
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

ensure_disk_part() {
	if [ -z "$boot_disk" ] || [ -z "$boot_part" ]; then
		df_out=$(df --output=source /boot/efi | tail -1)
		[ -n "$boot_disk" ] || boot_disk=/dev/$(lsblk -no PKNAME "$df_out")
		[ -n "$boot_part" ] || boot_part=$(lsblk -no PARTN "$df_out")
	fi
}

create_entry_if_missing() {
	entry_label=$1
	entry_loader=$2
	entry_loader=$(canonical_loader "$entry_loader")
	created_entry_num=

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
					created_entry_num=$num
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
			printf 'Creating EFI entry: %s (%s)\n' "$entry_label" "$entry_loader"
			create_output=$(efibootmgr -c -d "$boot_disk" -p "$boot_part" \
				-L "$entry_label" -l "$entry_loader" -u 2>&1)
			efi_updated=1
			efi_state_cache=
			created_entry_num=$(printf '%s\n' "$create_output" |
				awk '/^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]\*/ {
					num=substr($1,5,4)
				} END { print num }')
			if [ -n "$created_entry_num" ]; then
				managed_entry_num=$created_entry_num
			fi
		fi
	fi

	if [ -z "$managed_entry_num" ] && [ "$dry_run" -ne 1 ]; then
		while IFS='|' read -r num label loader; do
			[ -n "$num" ] || continue
			canon_loader=$(canonical_loader "$loader")
			if [ "$label" = "$entry_label" ] && [ "$canon_loader" = "$entry_loader" ]; then
				managed_entry_num=$num
				break
			fi
		done <<EOF
$(list_boot_entries)
EOF
	fi

	if [ "$dry_run" -ne 1 ] && [ -n "$managed_entry_num" ]; then
		printf 'EFI entry mapping: %s (%s) -> Boot%s\n' "$entry_label" "$entry_loader" "$managed_entry_num"
	fi
}

set_entry_priority() {
	priority_label=$1
	priority_loader=$2
	priority_num=
	boot_order=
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

	if [ -z "$efi_state_cache" ]; then
		efi_state_cache=$(efibootmgr 2>/dev/null)
	fi
	boot_order=$(printf '%s\n' "$efi_state_cache" | awk '/^BootOrder:/ { sub(/^[^:]*:[[:space:]]*/, ""); print }' | sed 's/[[:space:]]//g')

	if [ -z "$priority_num" ]; then
		if [ "$dry_run" -eq 1 ]; then
			dry_run_log "activate and place label \"$priority_label\" loader \"$priority_loader\" first in BootOrder"
			return 0
		fi
		echo "error: could not find EFI entry for label '$priority_label' loader '$priority_loader'" >&2
		exit 1
	fi
	case "$priority_num" in
		[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f])
			;;
		*)
			echo "error: invalid EFI entry number: '$priority_num'" >&2
			return 1
			;;
	esac

	new_order=$priority_num
	old_ifs=$IFS
	IFS=,
	for num in $boot_order; do
		if [ -n "$num" ] && [ "$num" != "$priority_num" ]; then
			if [ "$dry_run" -eq 1 ]; then
				case ",$deleted_bootnums," in
					*",$num,"*) continue ;;
				esac
			fi
			new_order="$new_order,$num"
		fi
	done
	IFS=$old_ifs

	if [ "$dry_run" -eq 1 ]; then
		active_state=$(printf '%s\n' "$efi_state_cache" | awk -v num="$priority_num" '$1 == "Boot" num "*" { print "active"; exit }')
		if [ "$active_state" != "active" ]; then
			efi_updated=1
			dry_run_log "efibootmgr -b $priority_num -a"
		fi
		if [ "$boot_order" != "$new_order" ]; then
			efi_updated=1
			dry_run_log "efibootmgr -o $new_order"
		fi
	else
		active_state=$(printf '%s\n' "$efi_state_cache" | awk -v num="$priority_num" '$1 == "Boot" num "*" { print "active"; exit }')
		if [ "$active_state" != "active" ]; then
			printf 'Activating EFI entry: %s (Boot%s)\n' "$priority_label" "$priority_num"
			efibootmgr -q -b "$priority_num" -a
			efi_updated=1
		fi
		if [ "$boot_order" != "$new_order" ]; then
			printf 'Updating EFI BootOrder: %s\n' "$new_order"
			efibootmgr -q -o "$new_order"
			efi_updated=1
		fi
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
			} else {
				hd_pos = index(line, ")/")
				if (hd_pos > 0) {
					loader = substr(line, hd_pos + 2)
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

resolve_pair() {
	if [ -n "$source_kernel" ] && [ -n "$source_initrd" ]; then
		return 0
	fi

	if [ -n "$source_kver" ]; then
		pair="$(uki_resolve_pair_for_kver "$source_kver" || true)"
		if [ -n "$pair" ]; then
			source_kernel=$(printf '%s\n' "$pair" | sed -n '1p')
			source_initrd=$(printf '%s\n' "$pair" | sed -n '2p')
			return 0
		fi
	fi

	running_kver=$(uname -r 2>/dev/null || true)
	pair=""
	if [ -n "$running_kver" ]; then
		pair="$(uki_resolve_pair_for_kver "$running_kver" || true)"
	fi
	if [ -z "$pair" ]; then
		pair="$(uki_find_latest_pair || true)"
	fi
	[ -n "$pair" ] || return 1
	source_kernel=$(printf '%s\n' "$pair" | sed -n '1p')
	source_initrd=$(printf '%s\n' "$pair" | sed -n '2p')
}

next_counter_marker() {
	counter_dir=$1
	counter_kernel_name=$2
	max_counter=0
	seen_counter_one=0
	for file in "$counter_dir"/"$counter_kernel_name"-*.efi; do
		[ -e "$file" ] || continue
		base_name=$(basename "$file" .efi)
		prefix="$counter_kernel_name-"
		case "$base_name" in
			"$prefix"*)
				marker=${base_name#"$prefix"}
				;;
			*)
				continue
				;;
		esac
		case "$marker" in
			''|*[!0-9]*)
				continue
				;;
		esac
		if [ "$marker" -eq 1 ]; then
			seen_counter_one=1
		fi
		if [ "$marker" -gt "$max_counter" ]; then
			max_counter=$marker
		fi
	done
	if [ "$seen_counter_one" -ne 1 ]; then
		printf '%s\n' "1"
		return 0
	fi
	printf '%s\n' "$((max_counter + 1))"
}

build_target() {
	build_kernel=$1
	build_initrd=$2
	build_signed=$3
	build_unsigned="${build_signed%.efi}-unsigned.efi"
	if [ "$allow_emergency_shell" -eq 1 ]; then
		if [ "$dry_run" -eq 1 ]; then
			dry_run_log "UKI_SIGNED_IMAGE=$build_signed UKI_UNSIGNED_IMAGE=$build_unsigned $build_bin --allow-emergency-shell --lockdown=$lockdown_mode $build_kernel $build_initrd $default_key $default_cert"
		else
			UKI_SIGNED_IMAGE="$build_signed" UKI_UNSIGNED_IMAGE="$build_unsigned" \
				"$build_bin" --allow-emergency-shell --lockdown="$lockdown_mode" \
				"$build_kernel" "$build_initrd" "$default_key" "$default_cert"
		fi
	else
		if [ "$dry_run" -eq 1 ]; then
			dry_run_log "UKI_SIGNED_IMAGE=$build_signed UKI_UNSIGNED_IMAGE=$build_unsigned $build_bin --disable-emergency-shell --lockdown=$lockdown_mode $build_kernel $build_initrd $default_key $default_cert"
		else
			UKI_SIGNED_IMAGE="$build_signed" UKI_UNSIGNED_IMAGE="$build_unsigned" \
				"$build_bin" --disable-emergency-shell --lockdown="$lockdown_mode" \
				"$build_kernel" "$build_initrd" "$default_key" "$default_cert"
		fi
	fi
	if [ "$dry_run" -ne 1 ] && [ -f "$build_signed" ]; then
		rm -f "$build_unsigned"
	fi
}

install_rolling_target() {
	build_kernel=$1
	build_initrd=$2
	prioritize=${3:-1}

	signed_dir=$(dirname "$signed_image")
	kver=$(uki_kernel_to_kver "$build_kernel" || true)
	if [ -n "$kver" ]; then
		kernel_name="vmlinuz-$kver"
	else
		kernel_name=$(basename "$build_kernel")
	fi
	case "$rolling_marker_mode" in
		timestamp)
			marker=$(date +%Y%m%d-%H%M%S)
			;;
		counter)
			marker=$(next_counter_marker "$signed_dir" "$kernel_name")
			;;
		*)
			echo "error: invalid rolling marker mode: $rolling_marker_mode" >&2
			echo "hint: use timestamp or counter" >&2
			exit 1
			;;
	esac
	rolling_base=$kernel_name
	rolling_image="$signed_dir/$rolling_base-$marker.efi"
	build_target "$build_kernel" "$build_initrd" "$rolling_image"

	if [ "$dry_run" -ne 1 ]; then
		[ -f "$rolling_image" ] || {
			echo "error: signed UKI not found: $rolling_image" >&2
			exit 1
		}
	fi

	rolling_loader=$(loader_for_esp_path "$rolling_image") || {
		echo "error: rolling image must be under /boot/efi: $rolling_image" >&2
		exit 1
	}
	rolling_loader=$(normalize_loader_path "$rolling_loader")
	rolling_label=$(build_mode_label "$kernel_name" "$marker")
	echo "Checking EFI rolling entry: $rolling_label"
	create_entry_if_missing "$rolling_label" "$rolling_loader"
	if [ "$prioritize" = "1" ]; then
		set_entry_priority "$rolling_label" "$rolling_loader" "$managed_entry_num"
	fi
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--signed-image=*)
			signed_image=${1#--signed-image=}
			signed_image_explicit=1
			shift
			;;
		--signed-image)
			[ "$#" -ge 2 ] || usage
			signed_image=$2
			signed_image_explicit=1
			shift 2
			;;
		--label=*)
			boot_label=${1#--label=}
			shift
			;;
		--label)
			[ "$#" -ge 2 ] || usage
			boot_label=$2
			shift 2
			;;
		--loader-path=*)
			loader_path=${1#--loader-path=}
			shift
			;;
		--loader-path)
			[ "$#" -ge 2 ] || usage
			loader_path=$2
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
		--kernel=*)
			source_kernel=${1#--kernel=}
			shift
			;;
		--kernel)
			[ "$#" -ge 2 ] || usage
			source_kernel=$2
			shift 2
			;;
		--initrd=*)
			source_initrd=${1#--initrd=}
			shift
			;;
		--initrd)
			[ "$#" -ge 2 ] || usage
			source_initrd=$2
			shift 2
			;;
		--kver=*)
			source_kver=${1#--kver=}
			shift
			;;
		--kver)
			[ "$#" -ge 2 ] || usage
			source_kver=$2
			shift 2
			;;
		--keep-count=*)
			rolling_keep_count=${1#--keep-count=}
			shift
			;;
		--keep-count)
			[ "$#" -ge 2 ] || usage
			rolling_keep_count=$2
			shift 2
			;;
		--marker-mode=*)
			rolling_marker_mode=${1#--marker-mode=}
			shift
			;;
		--marker-mode)
			[ "$#" -ge 2 ] || usage
			rolling_marker_mode=$2
			shift 2
			;;
		--dry-run)
			dry_run=1
			shift
			;;
		--)
			shift
			break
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

resolve_pair || { echo "error: could not resolve kernel/initrd pair" >&2; exit 1; }
[ -f "$source_kernel" ] || { echo "error: kernel missing: $source_kernel" >&2; exit 1; }
[ -f "$source_initrd" ] || { echo "error: initrd missing: $source_initrd" >&2; exit 1; }

install_rolling_target "$source_kernel" "$source_initrd" "1"

if [ -n "$rolling_keep_count" ]; then
	case "$rolling_keep_count" in
		*[!0-9]*|'')
			echo "error: UKI_ROLLING_KEEP_COUNT must be a positive integer when set" >&2
			exit 1
			;;
		0)
			echo "error: UKI_ROLLING_KEEP_COUNT must be greater than zero" >&2
			exit 1
			;;
	esac
	case "$rolling_marker_mode" in
		timestamp|counter)
			;;
		*)
			echo "error: UKI_ROLLING_MARKER_MODE must be timestamp or counter" >&2
			exit 1
			;;
	esac

	running_kver=$(uname -r 2>/dev/null || true)
	running_kernel=""
	running_kernel_name=""
	if [ -n "$running_kver" ]; then
		running_kernel=$(uki_resolve_kernel_for_kver "$running_kver" || true)
	fi
	if [ -z "$running_kernel" ]; then
		running_pair=$(uki_find_latest_pair || true)
		running_kernel=$(printf '%s\n' "$running_pair" | sed -n '1p')
	fi
	if [ -n "$running_kernel" ]; then
		running_kernel_name=$(basename "$running_kernel")
		running_kver=$(uki_kernel_to_kver "$running_kernel" || true)
		if [ -n "$running_kver" ]; then
			running_kernel_name="vmlinuz-$running_kver"
		fi
	fi

	managed_files=$(
		ls -1 "$signed_dir"/*.efi 2>/dev/null | \
			awk '
				/-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]\.efi$/ || /-[0-9]+\.efi$/ {
					file = $0
					print file
				}
			' | while IFS= read -r file; do
				mtime=$(stat -Lc '%Y' -- "$file" 2>/dev/null || true)
				[ -n "$mtime" ] || continue
				printf '%s|%s\n' "$mtime" "$file"
			done | sort -t'|' -k1,1nr -k2,2r | cut -d'|' -f2- || true
	)
	if [ "$dry_run" -eq 1 ]; then
		dry_run_log "rolling cleanup keep-count=$rolling_keep_count across rolling EFI images"
		managed_files=$(printf '%s\n%s\n' "$rolling_image" "$managed_files" | awk 'NF && !seen[$0]++')
	fi

	old_files=$(printf '%s\n' "$managed_files" | awk -v keep="$rolling_keep_count" 'NF { n++; if (n > keep) print }')
	if [ -z "$old_files" ]; then
		if [ "$dry_run" -eq 1 ]; then
			dry_run_log "rolling cleanup: no expirations"
		fi
	else
		for old_file in $old_files; do
			if [ "$old_file" = "$rolling_image" ]; then
				continue
			fi
			if [ -n "$running_kernel_name" ]; then
				case "$old_file" in
					"$signed_dir/$running_kernel_name"-[0-9]*-[0-9]*.efi)
						continue
						;;
					"$signed_dir/$running_kernel_name"-[0-9]*.efi)
						continue
						;;
				esac
			fi

			old_loader=$(loader_for_esp_path "$old_file") || continue
			old_loader=$(normalize_loader_path "$old_loader")
			canon_old_loader=$(canonical_loader "$old_loader")

			list_boot_entries | while IFS='|' read -r num label loader; do
				if [ "$(canonical_loader "$loader")" = "$canon_old_loader" ]; then
					delete_boot_entry "$num"
				fi
			done
			if [ "$dry_run" -eq 1 ]; then
				dry_run_log "rm -f $old_file"
			else
				rm -f "$old_file"
			fi
		done
	fi
fi

report_efi_status
echo "UKI install complete"
