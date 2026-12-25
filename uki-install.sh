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
install_model=${UKI_INSTALL_MODEL:-dual}
dry_run=0
managed_entry_num=
deleted_bootnums=
efi_state_cache=
efi_updated=0
source_kver=${UKI_SOURCE_KVER:-}
source_kernel=${UKI_SOURCE_KERNEL:-}
source_initrd=${UKI_SOURCE_INITRD:-}

kernel_boot_dir=${UKI_KERNEL_BOOT_DIR:-/boot}
dual_current_file=${UKI_DUAL_CURRENT_FILE:-vmlinuz}
dual_old_file=${UKI_DUAL_OLD_FILE:-vmlinuz.old}
dual_current_label=${UKI_DUAL_CURRENT_LABEL:-$distro_name Kernel Current}
dual_old_label=${UKI_DUAL_OLD_LABEL:-$distro_name Kernel Old}

build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}

rolling_keep_count=${UKI_ROLLING_KEEP_COUNT:-}
single_label=${UKI_SINGLE_LABEL:-$boot_label}
single_label_explicit=0
if [ "${UKI_SINGLE_LABEL+x}" = x ]; then
	single_label_explicit=1
fi

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_LOADER_PATH UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_DISTRO_TOKEN UKI_DISTRO_NAME \
	UKI_SOURCE_KVER UKI_SOURCE_KERNEL UKI_SOURCE_INITRD \
	UKI_INSTALL_MODEL UKI_KERNEL_BOOT_DIR UKI_DUAL_CURRENT_FILE UKI_DUAL_OLD_FILE \
	UKI_DUAL_CURRENT_LABEL UKI_DUAL_OLD_LABEL \
	UKI_ROLLING_KEEP_COUNT UKI_SINGLE_LABEL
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
	UKI_INSTALL_MODEL UKI_KERNEL_BOOT_DIR UKI_DUAL_CURRENT_FILE UKI_DUAL_OLD_FILE \
	UKI_DUAL_CURRENT_LABEL UKI_DUAL_OLD_LABEL \
	UKI_ROLLING_KEEP_COUNT UKI_SINGLE_LABEL
do
	eval "if [ \"\${${var}_SET}\" -eq 1 ]; then $var=\${${var}_OVERRIDE}; fi"
done

signed_image=${UKI_SIGNED_IMAGE:-}
boot_label=${UKI_BOOT_LABEL:-UKI Direct}
loader_path=${UKI_BOOT_LOADER_PATH:-}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
install_model=${UKI_INSTALL_MODEL:-dual}
distro_token=${UKI_DISTRO_TOKEN:-$distro_token}
distro_name=${UKI_DISTRO_NAME:-$distro_name}
distro_token=$(printf '%s' "$distro_token" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/-/g')
[ -n "$distro_token" ] || distro_token=linux
source_kver=${UKI_SOURCE_KVER:-}
source_kernel=${UKI_SOURCE_KERNEL:-}
source_initrd=${UKI_SOURCE_INITRD:-}
kernel_boot_dir=${UKI_KERNEL_BOOT_DIR:-/boot}
dual_current_file=${UKI_DUAL_CURRENT_FILE:-vmlinuz}
dual_old_file=${UKI_DUAL_OLD_FILE:-vmlinuz.old}
dual_current_label=${UKI_DUAL_CURRENT_LABEL:-$distro_name Kernel Current}
dual_old_label=${UKI_DUAL_OLD_LABEL:-$distro_name Kernel Old}
build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}
rolling_keep_count=${UKI_ROLLING_KEEP_COUNT:-}
efi_dir=${UKI_EFI_DIR:-/boot/efi/EFI/$distro_token}
signed_image=${UKI_SIGNED_IMAGE:-$efi_dir/linux-signed.efi}
single_label=${UKI_SINGLE_LABEL:-$boot_label}

usage() {
	echo "usage: $0 [options]" >&2
	echo "options:" >&2
	echo "  --signed-image=PATH          Signed UKI image path (default: \$UKI_EFI_DIR/<kernel-name>.efi)" >&2
	echo "  --model=single|dual|rolling  UEFI entry model (default: dual)" >&2
	echo "  --label=TEXT                 EFI boot entry label (default: UKI Direct)" >&2
	echo "  --loader-path=PATH           EFI loader path (default derived from signed image)" >&2
	echo "  --disk=PATH                  EFI disk for boot entry (default resolved from /boot/efi)" >&2
	echo "  --part=NUM                   EFI partition number (default resolved from /boot/efi)" >&2
	echo "  --kernel=PATH                Build kernel override for this run" >&2
	echo "  --initrd=PATH                Build initrd override for this run" >&2
	echo "  --kver=VERSION               Build kernel version hint for this run" >&2
	echo "  --keep-count=N               Rolling mode keep count (default: unset = no cleanup)" >&2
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

derive_initrd_name() {
	kname=$1
	case "$kname" in
		vmlinuz*) printf 'initrd.img%s\n' "${kname#vmlinuz}" ;;
		*) return 1 ;;
	esac
}

find_latest_pair() {
	for k in $(ls -1vr /boot/vmlinuz-* 2>/dev/null || true); do
		[ -e "$k" ] || continue
		ver=${k#/boot/vmlinuz-}
		i=/boot/initrd.img-$ver
		if [ -f "$i" ]; then
			printf '%s\n%s\n' "$k" "$i"
			return 0
		fi
	done
	return 1
}

resolve_pair() {
	if [ -n "$source_kernel" ] && [ -n "$source_initrd" ]; then
		return 0
	fi

	if [ -n "$source_kver" ]; then
		k_guess=/boot/vmlinuz-$source_kver
		i_guess=/boot/initrd.img-$source_kver
		if [ -f "$k_guess" ] && [ -f "$i_guess" ]; then
			source_kernel="$k_guess"
			source_initrd="$i_guess"
			return 0
		fi
	fi

	pair="$(find_latest_pair || true)"
	[ -n "$pair" ] || return 1
	source_kernel=$(printf '%s\n' "$pair" | sed -n '1p')
	source_initrd=$(printf '%s\n' "$pair" | sed -n '2p')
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
		--model=*)
			install_model=${1#--model=}
			shift
			;;
		--model)
			[ "$#" -ge 2 ] || usage
			install_model=$2
			shift 2
			;;
		--label=*)
			boot_label=${1#--label=}
			single_label_explicit=1
			single_label=$boot_label
			shift
			;;
		--label)
			[ "$#" -ge 2 ] || usage
			boot_label=$2
			single_label_explicit=1
			single_label=$boot_label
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

case "$install_model" in
	single|dual|rolling)
		;;
	*)
		echo "error: invalid install model: $install_model" >&2
		echo "hint: use single, dual, or rolling" >&2
		exit 1
		;;
esac

ensure_disk_part

if [ "$install_model" = "single" ]; then
	if [ "$dry_run" -ne 1 ]; then
		[ -x "$build_bin" ] || { echo "error: UKI build script not found: $build_bin" >&2; exit 1; }
		[ -f "$default_key" ] || { echo "error: signing key missing: $default_key" >&2; exit 1; }
		[ -f "$default_cert" ] || { echo "error: signing cert missing: $default_cert" >&2; exit 1; }
	fi
	resolve_pair || { echo "error: could not resolve kernel/initrd pair" >&2; exit 1; }
	[ -f "$source_kernel" ] || { echo "error: kernel missing: $source_kernel" >&2; exit 1; }
	[ -f "$source_initrd" ] || { echo "error: initrd missing: $source_initrd" >&2; exit 1; }
	source_kernel_name=$(basename "$source_kernel")
	if [ "$signed_image_explicit" -ne 1 ]; then
		signed_image="$efi_dir/$source_kernel_name.efi"
	fi
	if [ "$single_label_explicit" -ne 1 ]; then
		single_label=$source_kernel_name
	fi
	build_target "$source_kernel" "$source_initrd" "$signed_image"

	if [ "$dry_run" -ne 1 ]; then
		[ -f "$signed_image" ] || {
			echo "error: signed UKI not found: $signed_image" >&2
			exit 1
		}
	fi

	if [ -z "$loader_path" ]; then
		loader_path=$(loader_for_esp_path "$signed_image") || {
			echo "error: loader path is required for signed image outside /boot/efi: $signed_image" >&2
			exit 1
		}
	fi
	loader_path=$(normalize_loader_path "$loader_path")
	echo "Checking EFI entry: $single_label"
	create_entry_if_missing "$single_label" "$loader_path"
	set_entry_priority "$single_label" "$loader_path" "$managed_entry_num"
	report_efi_status
	echo "UKI install complete"
	exit 0
fi

if [ "$install_model" = "dual" ]; then
	if [ "$dry_run" -ne 1 ]; then
		[ -x "$build_bin" ] || { echo "error: UKI build script not found: $build_bin" >&2; exit 1; }
		[ -f "$default_key" ] || { echo "error: signing key missing: $default_key" >&2; exit 1; }
		[ -f "$default_cert" ] || { echo "error: signing cert missing: $default_cert" >&2; exit 1; }
	fi

	current_path="$kernel_boot_dir/$dual_current_file"
	old_path="$kernel_boot_dir/$dual_old_file"
	current_signed="$efi_dir/$(basename "${dual_current_file%.efi}.efi")"
	old_signed="$efi_dir/$(basename "${dual_old_file%.efi}.efi")"

	if [ "${UKI_DUAL_CURRENT_INITRD_FILE+x}" = x ]; then
		current_initrd="$kernel_boot_dir/$UKI_DUAL_CURRENT_INITRD_FILE"
	else
		current_initrd_name=$(derive_initrd_name "$dual_current_file" || true)
		current_initrd="$kernel_boot_dir/$current_initrd_name"
	fi
	if [ "${UKI_DUAL_OLD_INITRD_FILE+x}" = x ]; then
		old_initrd="$kernel_boot_dir/$UKI_DUAL_OLD_INITRD_FILE"
	else
		old_initrd_name=$(derive_initrd_name "$dual_old_file" || true)
		old_initrd="$kernel_boot_dir/$old_initrd_name"
	fi

	[ -f "$current_path" ] || { echo "error: dual current kernel missing: $current_path" >&2; exit 1; }
	[ -f "$current_initrd" ] || { echo "error: dual current initrd missing: $current_initrd" >&2; exit 1; }
	build_target "$current_path" "$current_initrd" "$current_signed"

	if [ -f "$old_path" ] && [ -f "$old_initrd" ]; then
		if [ ! -f "$old_signed" ]; then
			build_target "$old_path" "$old_initrd" "$old_signed"
		fi
	fi

	dual_current_loader=$(loader_for_esp_path "$current_signed") || {
		echo "error: could not derive dual current loader path from UKI_EFI_DIR and UKI_DUAL_CURRENT_FILE" >&2
		exit 1
	}
	dual_old_loader=$(loader_for_esp_path "$old_signed") || {
		echo "error: could not derive dual old loader path from UKI_EFI_DIR and UKI_DUAL_OLD_FILE" >&2
		exit 1
	}
	dual_current_loader=$(normalize_loader_path "$dual_current_loader")
	dual_old_loader=$(normalize_loader_path "$dual_old_loader")

	echo "Checking EFI dual entries"
	if [ -f "$current_path" ]; then
		managed_entry_num=
		create_entry_if_missing "$dual_current_label" "$dual_current_loader"
		dual_current_entry_num=$managed_entry_num
	fi
	if [ -f "$old_path" ]; then
		managed_entry_num=
		create_entry_if_missing "$dual_old_label" "$dual_old_loader"
		dual_old_entry_num=$managed_entry_num
	fi
	set_entry_priority "$dual_current_label" "$dual_current_loader" "$dual_current_entry_num"
	if [ -n "$dual_current_entry_num" ]; then
		printf 'Kernel EFI mapping: vmlinuz -> Boot%s (%s)\n' "$dual_current_entry_num" "$dual_current_label"
	fi
	if [ -n "$dual_old_entry_num" ]; then
		printf 'Kernel EFI mapping: vmlinuz.old -> Boot%s (%s)\n' "$dual_old_entry_num" "$dual_old_label"
	fi
	report_efi_status
	echo "UKI install complete"
	exit 0
fi

if [ "$dry_run" -ne 1 ]; then
	[ -x "$build_bin" ] || { echo "error: UKI build script not found: $build_bin" >&2; exit 1; }
	[ -f "$default_key" ] || { echo "error: signing key missing: $default_key" >&2; exit 1; }
	[ -f "$default_cert" ] || { echo "error: signing cert missing: $default_cert" >&2; exit 1; }
fi
resolve_pair || { echo "error: could not resolve kernel/initrd pair" >&2; exit 1; }
[ -f "$source_kernel" ] || { echo "error: kernel missing: $source_kernel" >&2; exit 1; }
[ -f "$source_initrd" ] || { echo "error: initrd missing: $source_initrd" >&2; exit 1; }

signed_dir=$(dirname "$signed_image")
source_kernel_name=$(basename "$source_kernel")
timestamp=$(date +%Y%m%d-%H%M%S)
rolling_base=$source_kernel_name
rolling_image="$signed_dir/$rolling_base-$timestamp.efi"
build_target "$source_kernel" "$source_initrd" "$rolling_image"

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
rolling_label="$distro_name $source_kernel_name $timestamp"
echo "Checking EFI rolling entry: $rolling_label"
create_entry_if_missing "$rolling_label" "$rolling_loader"
set_entry_priority "$rolling_label" "$rolling_loader" "$managed_entry_num"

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

	managed_prefix="$signed_dir/$rolling_base-"
	set -- "$managed_prefix"*.efi
	if [ -e "$1" ]; then
		old_files=$(ls -1 "$managed_prefix"*.efi 2>/dev/null | sort -r | awk "NR>$rolling_keep_count")
		for old_file in $old_files; do
			[ "$old_file" = "$rolling_image" ] && continue
			old_loader=$(loader_for_esp_path "$old_file") || continue
			old_loader=$(normalize_loader_path "$old_loader")

			list_boot_entries | while IFS='|' read -r num label loader; do
				if [ "$loader" = "$old_loader" ]; then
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
