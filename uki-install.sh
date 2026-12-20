#!/bin/sh
set -eu

signed_image=${UKI_SIGNED_IMAGE:-}
boot_label=${UKI_BOOT_LABEL:-UKI Direct}
loader_path=${UKI_BOOT_LOADER_PATH:-}
boot_disk=${UKI_BOOT_DISK:-}
boot_part=${UKI_BOOT_PART:-}
install_model=${UKI_INSTALL_MODEL:-single}

kernel_boot_dir=${UKI_KERNEL_BOOT_DIR:-/boot}
dual_current_file=${UKI_DUAL_CURRENT_FILE:-vmlinuz}
dual_old_file=${UKI_DUAL_OLD_FILE:-vmlinuz.old}
dual_current_label=${UKI_DUAL_CURRENT_LABEL:-UKI Kernel Current}
dual_old_label=${UKI_DUAL_OLD_LABEL:-UKI Kernel Old}

rolling_label_prefix=${UKI_ROLLING_LABEL_PREFIX:-$boot_label}
rolling_keep_count=${UKI_ROLLING_KEEP_COUNT:-}
single_label=${UKI_SINGLE_LABEL:-$boot_label}

for var in \
	UKI_SIGNED_IMAGE UKI_BOOT_LABEL UKI_BOOT_LOADER_PATH UKI_BOOT_DISK UKI_BOOT_PART \
	UKI_EFI_DIR \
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
	UKI_EFI_DIR \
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
kernel_boot_dir=${UKI_KERNEL_BOOT_DIR:-/boot}
dual_current_file=${UKI_DUAL_CURRENT_FILE:-vmlinuz}
dual_old_file=${UKI_DUAL_OLD_FILE:-vmlinuz.old}
dual_current_label=${UKI_DUAL_CURRENT_LABEL:-UKI Kernel Current}
dual_old_label=${UKI_DUAL_OLD_LABEL:-UKI Kernel Old}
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
	echo "  --keep-count=N               Rolling mode keep count (default: unset = no cleanup)" >&2
	exit 1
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

	if ! efibootmgr | grep -F "$entry_label" | grep -Fq "File($entry_loader)"; then
		efibootmgr --create \
			--disk "$boot_disk" \
			--part "$boot_part" \
			--label "$entry_label" \
			--loader "$entry_loader" \
			--unicode
	fi
}

list_boot_entries() {
	efibootmgr | awk '
		/^Boot[0-9A-Fa-f]{4}\*/ {
			num = substr($1, 5, 4)
			line = $0
			sub(/^Boot[0-9A-Fa-f]{4}\* /, "", line)
			label = line
			sub(/[[:space:]]+HD\(.*$/, "", label)
			loader = ""
			if (match(line, /File\(([^)]*)\)/, m)) {
				loader = m[1]
			}
			print num "|" label "|" loader
		}
	'
}

delete_boot_entry() {
	bootnum=$1
	efibootmgr --bootnum "$bootnum" --delete-bootnum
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
		--keep-count=*)
			rolling_keep_count=${1#--keep-count=}
			shift
			;;
		--keep-count)
			[ "$#" -ge 2 ] || usage
			rolling_keep_count=$2
			shift 2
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
	[ -f "$signed_image" ] || {
		echo "error: signed UKI not found: $signed_image" >&2
		exit 1
	}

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
	current_path="$kernel_boot_dir/$dual_current_file"
	old_path="$kernel_boot_dir/$dual_old_file"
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

[ -f "$signed_image" ] || {
	echo "error: signed UKI not found: $signed_image" >&2
	exit 1
}

signed_dir=$(dirname "$signed_image")
signed_file=$(basename "$signed_image")
signed_base=${signed_file%.efi}
timestamp=$(date +%Y%m%d-%H%M%S)
rolling_image="$signed_dir/$signed_base-$timestamp.efi"
cp -f "$signed_image" "$rolling_image"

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
			rm -f "$old_file"
		done
	fi
fi
