#!/bin/sh
set -eu

signed_image=${UKI_SIGNED_IMAGE:-}
boot_label=${UKI_BOOT_LABEL:-UKI Direct}
loader_path=${UKI_BOOT_LOADER_PATH:-}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
install_model=${UKI_INSTALL_MODEL:-single}
dry_run=0
source_kver=${UKI_SOURCE_KVER:-}
source_kernel=${UKI_SOURCE_KERNEL:-}
source_initrd=${UKI_SOURCE_INITRD:-}

kernel_boot_dir=${UKI_KERNEL_BOOT_DIR:-/boot}
dual_current_file=${UKI_DUAL_CURRENT_FILE:-vmlinuz}
dual_old_file=${UKI_DUAL_OLD_FILE:-vmlinuz.old}
dual_current_label=${UKI_DUAL_CURRENT_LABEL:-UKI Kernel Current}
dual_old_label=${UKI_DUAL_OLD_LABEL:-UKI Kernel Old}

build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}

rolling_label_prefix=${UKI_ROLLING_LABEL_PREFIX:-$boot_label}
rolling_keep_count=${UKI_ROLLING_KEEP_COUNT:-}
single_label=${UKI_SINGLE_LABEL:-$boot_label}

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_LOADER_PATH UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_SOURCE_KVER UKI_SOURCE_KERNEL UKI_SOURCE_INITRD \
	UKI_INSTALL_MODEL UKI_KERNEL_BOOT_DIR UKI_DUAL_CURRENT_FILE UKI_DUAL_OLD_FILE \
	UKI_DUAL_CURRENT_LABEL UKI_DUAL_OLD_LABEL \
	UKI_ROLLING_LABEL_PREFIX UKI_ROLLING_KEEP_COUNT UKI_SINGLE_LABEL
do
	eval "if [ \"\${$var+x}\" = x ]; then ${var}_OVERRIDE=\${$var}; ${var}_SET=1; else ${var}_SET=0; fi"
done

if [ -r /etc/default/uki-tools ]; then
	. /etc/default/uki-tools
fi

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_LOADER_PATH UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR UKI_BUILD_BIN MOK_KEY_PATH MOK_CERT_PATH UKI_LOCKDOWN_MODE UKI_ALLOW_EMERGENCY_SHELL \
	UKI_SOURCE_KVER UKI_SOURCE_KERNEL UKI_SOURCE_INITRD \
	UKI_INSTALL_MODEL UKI_KERNEL_BOOT_DIR UKI_DUAL_CURRENT_FILE UKI_DUAL_OLD_FILE \
	UKI_DUAL_CURRENT_LABEL UKI_DUAL_OLD_LABEL \
	UKI_ROLLING_LABEL_PREFIX UKI_ROLLING_KEEP_COUNT UKI_SINGLE_LABEL
do
	eval "if [ \"\${${var}_SET}\" -eq 1 ]; then $var=\${${var}_OVERRIDE}; fi"
done

signed_image=${UKI_SIGNED_IMAGE:-}
boot_label=${UKI_BOOT_LABEL:-UKI Direct}
loader_path=${UKI_BOOT_LOADER_PATH:-}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
install_model=${UKI_INSTALL_MODEL:-single}
source_kver=${UKI_SOURCE_KVER:-}
source_kernel=${UKI_SOURCE_KERNEL:-}
source_initrd=${UKI_SOURCE_INITRD:-}
kernel_boot_dir=${UKI_KERNEL_BOOT_DIR:-/boot}
dual_current_file=${UKI_DUAL_CURRENT_FILE:-vmlinuz}
dual_old_file=${UKI_DUAL_OLD_FILE:-vmlinuz.old}
dual_current_label=${UKI_DUAL_CURRENT_LABEL:-UKI Kernel Current}
dual_old_label=${UKI_DUAL_OLD_LABEL:-UKI Kernel Old}
build_bin=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}
rolling_label_prefix=${UKI_ROLLING_LABEL_PREFIX:-$boot_label}
rolling_keep_count=${UKI_ROLLING_KEEP_COUNT:-}
efi_dir=${UKI_EFI_DIR:-/boot/efi/EFI}
signed_image=${UKI_SIGNED_IMAGE:-$efi_dir/linux-signed.efi}
single_label=${UKI_SINGLE_LABEL:-$boot_label}

usage() {
	echo "usage: $0 [options]" >&2
	echo "options:" >&2
	echo "  --signed-image=PATH          Signed UKI image path (default: \$UKI_EFI_DIR/linux-signed.efi)" >&2
	echo "  --model=single|dual|rolling  UEFI entry model (default: single)" >&2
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

	exact_match=0
	while IFS='|' read -r num label loader; do
		[ -n "$num" ] || continue
		if [ "$loader" = "$entry_loader" ]; then
			if [ "$label" = "$entry_label" ]; then
				exact_match=1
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
			dry_run_log "efibootmgr --create --disk $boot_disk --part $boot_part --label \"$entry_label\" --loader \"$entry_loader\" --unicode"
		else
			efibootmgr --create \
				--disk "$boot_disk" \
				--part "$boot_part" \
				--label "$entry_label" \
				--loader "$entry_loader" \
				--unicode
		fi
	fi
}

list_boot_entries() {
	efibootmgr | awk '
		/^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]\*/ {
			num = substr($1, 5, 4)
			line = $0
			sub(/^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]\* /, "", line)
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
		dry_run_log "efibootmgr --bootnum $bootnum --delete-bootnum"
	else
		efibootmgr --bootnum "$bootnum" --delete-bootnum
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
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--signed-image=*)
			signed_image=${1#--signed-image=}
			shift
			;;
		--signed-image)
			[ "$#" -ge 2 ] || usage
			signed_image=$2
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
	[ -x "$build_bin" ] || { echo "error: UKI build script not found: $build_bin" >&2; exit 1; }
	[ -f "$default_key" ] || { echo "error: signing key missing: $default_key" >&2; exit 1; }
	[ -f "$default_cert" ] || { echo "error: signing cert missing: $default_cert" >&2; exit 1; }
	resolve_pair || { echo "error: could not resolve kernel/initrd pair" >&2; exit 1; }
	[ -f "$source_kernel" ] || { echo "error: kernel missing: $source_kernel" >&2; exit 1; }
	[ -f "$source_initrd" ] || { echo "error: initrd missing: $source_initrd" >&2; exit 1; }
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
	create_entry_if_missing "$single_label" "$loader_path"
	exit 0
fi

if [ "$install_model" = "dual" ]; then
	[ -x "$build_bin" ] || { echo "error: UKI build script not found: $build_bin" >&2; exit 1; }
	[ -f "$default_key" ] || { echo "error: signing key missing: $default_key" >&2; exit 1; }
	[ -f "$default_cert" ] || { echo "error: signing cert missing: $default_cert" >&2; exit 1; }

	current_path="$kernel_boot_dir/$dual_current_file"
	old_path="$kernel_boot_dir/$dual_old_file"
	current_signed="$efi_dir/$dual_current_file"
	old_signed="$efi_dir/$dual_old_file"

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

	dual_current_loader=$(loader_for_esp_path "$efi_dir/$dual_current_file") || {
		echo "error: could not derive dual current loader path from UKI_EFI_DIR and UKI_DUAL_CURRENT_FILE" >&2
		exit 1
	}
	dual_old_loader=$(loader_for_esp_path "$efi_dir/$dual_old_file") || {
		echo "error: could not derive dual old loader path from UKI_EFI_DIR and UKI_DUAL_OLD_FILE" >&2
		exit 1
	}
	dual_current_loader=$(normalize_loader_path "$dual_current_loader")
	dual_old_loader=$(normalize_loader_path "$dual_old_loader")

	if [ -f "$current_path" ]; then
		create_entry_if_missing "$dual_current_label" "$dual_current_loader"
	fi
	if [ -f "$old_path" ]; then
		create_entry_if_missing "$dual_old_label" "$dual_old_loader"
	fi
	exit 0
fi

[ -x "$build_bin" ] || { echo "error: UKI build script not found: $build_bin" >&2; exit 1; }
[ -f "$default_key" ] || { echo "error: signing key missing: $default_key" >&2; exit 1; }
[ -f "$default_cert" ] || { echo "error: signing cert missing: $default_cert" >&2; exit 1; }
resolve_pair || { echo "error: could not resolve kernel/initrd pair" >&2; exit 1; }
[ -f "$source_kernel" ] || { echo "error: kernel missing: $source_kernel" >&2; exit 1; }
[ -f "$source_initrd" ] || { echo "error: initrd missing: $source_initrd" >&2; exit 1; }
build_target "$source_kernel" "$source_initrd" "$signed_image"

if [ "$dry_run" -ne 1 ]; then
	[ -f "$signed_image" ] || {
		echo "error: signed UKI not found: $signed_image" >&2
		exit 1
	}
fi

signed_dir=$(dirname "$signed_image")
signed_file=$(basename "$signed_image")
signed_base=${signed_file%.efi}
timestamp=$(date +%Y%m%d-%H%M%S)
rolling_image="$signed_dir/$signed_base-$timestamp.efi"
if [ "$dry_run" -eq 1 ]; then
	dry_run_log "cp -f $signed_image $rolling_image"
else
	cp -f "$signed_image" "$rolling_image"
fi

rolling_loader=$(loader_for_esp_path "$rolling_image") || {
	echo "error: rolling image must be under /boot/efi: $rolling_image" >&2
	exit 1
}
rolling_loader=$(normalize_loader_path "$rolling_loader")
rolling_label="$rolling_label_prefix $timestamp"
create_entry_if_missing "$rolling_label" "$rolling_loader"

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

	managed_prefix="$signed_dir/$signed_base-"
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
