#!/bin/sh
set -eu

build_override_set=0
if [ "${UKI_BUILD_BIN+x}" = x ]; then
	build_override_set=1
	build_override=$UKI_BUILD_BIN
fi

install_override_set=0
if [ "${UKI_INSTALL_BIN+x}" = x ]; then
	install_override_set=1
	install_override=$UKI_INSTALL_BIN
fi

lock_override_set=0
if [ "${UKI_LOCK_FILE+x}" = x ]; then
	lock_override_set=1
	lock_override=$UKI_LOCK_FILE
fi

key_override_set=0
if [ "${MOK_KEY_PATH+x}" = x ]; then
	key_override_set=1
	key_override=$MOK_KEY_PATH
fi

cert_override_set=0
if [ "${MOK_CERT_PATH+x}" = x ]; then
	cert_override_set=1
	cert_override=$MOK_CERT_PATH
fi

efi_dir_override_set=0
if [ "${UKI_EFI_DIR+x}" = x ]; then
	efi_dir_override_set=1
	efi_dir_override=$UKI_EFI_DIR
fi

lockdown_override_set=0
if [ "${UKI_LOCKDOWN_MODE+x}" = x ]; then
	lockdown_override_set=1
	lockdown_override=$UKI_LOCKDOWN_MODE
fi

emergency_override_set=0
if [ "${UKI_ALLOW_EMERGENCY_SHELL+x}" = x ]; then
	emergency_override_set=1
	emergency_override=$UKI_ALLOW_EMERGENCY_SHELL
fi

install_model_override_set=0
if [ "${UKI_INSTALL_MODEL+x}" = x ]; then
	install_model_override_set=1
	install_model_override=$UKI_INSTALL_MODEL
fi

kernel_boot_dir_override_set=0
if [ "${UKI_KERNEL_BOOT_DIR+x}" = x ]; then
	kernel_boot_dir_override_set=1
	kernel_boot_dir_override=$UKI_KERNEL_BOOT_DIR
fi

dual_current_file_override_set=0
if [ "${UKI_DUAL_CURRENT_FILE+x}" = x ]; then
	dual_current_file_override_set=1
	dual_current_file_override=$UKI_DUAL_CURRENT_FILE
fi

dual_old_file_override_set=0
if [ "${UKI_DUAL_OLD_FILE+x}" = x ]; then
	dual_old_file_override_set=1
	dual_old_file_override=$UKI_DUAL_OLD_FILE
fi

dual_current_initrd_override_set=0
if [ "${UKI_DUAL_CURRENT_INITRD_FILE+x}" = x ]; then
	dual_current_initrd_override_set=1
	dual_current_initrd_override=$UKI_DUAL_CURRENT_INITRD_FILE
fi

dual_old_initrd_override_set=0
if [ "${UKI_DUAL_OLD_INITRD_FILE+x}" = x ]; then
	dual_old_initrd_override_set=1
	dual_old_initrd_override=$UKI_DUAL_OLD_INITRD_FILE
fi

if [ -r /etc/default/uki-tools ]; then
	. /etc/default/uki-tools
fi

if [ "$build_override_set" -eq 1 ]; then
	UKI_BUILD_BIN=$build_override
fi
if [ "$install_override_set" -eq 1 ]; then
	UKI_INSTALL_BIN=$install_override
fi
if [ "$lock_override_set" -eq 1 ]; then
	UKI_LOCK_FILE=$lock_override
fi
if [ "$key_override_set" -eq 1 ]; then
	MOK_KEY_PATH=$key_override
fi
if [ "$cert_override_set" -eq 1 ]; then
	MOK_CERT_PATH=$cert_override
fi
if [ "$efi_dir_override_set" -eq 1 ]; then
	UKI_EFI_DIR=$efi_dir_override
fi
if [ "$install_model_override_set" -eq 1 ]; then
	UKI_INSTALL_MODEL=$install_model_override
fi
if [ "$kernel_boot_dir_override_set" -eq 1 ]; then
	UKI_KERNEL_BOOT_DIR=$kernel_boot_dir_override
fi
if [ "$dual_current_file_override_set" -eq 1 ]; then
	UKI_DUAL_CURRENT_FILE=$dual_current_file_override
fi
if [ "$dual_old_file_override_set" -eq 1 ]; then
	UKI_DUAL_OLD_FILE=$dual_old_file_override
fi
if [ "$dual_current_initrd_override_set" -eq 1 ]; then
	UKI_DUAL_CURRENT_INITRD_FILE=$dual_current_initrd_override
fi
if [ "$dual_old_initrd_override_set" -eq 1 ]; then
	UKI_DUAL_OLD_INITRD_FILE=$dual_old_initrd_override
fi

ukibuild=${UKI_BUILD_BIN:-/usr/sbin/uki-build.sh}
ukiinstall=${UKI_INSTALL_BIN:-/usr/sbin/uki-install.sh}
lock_file=${UKI_LOCK_FILE:-/run/lock/luks-root-smartcard-uki.lock}
default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
install_model=${UKI_INSTALL_MODEL:-single}
kernel_boot_dir=${UKI_KERNEL_BOOT_DIR:-/boot}
dual_current_file=${UKI_DUAL_CURRENT_FILE:-vmlinuz}
dual_old_file=${UKI_DUAL_OLD_FILE:-vmlinuz.old}
efi_dir=${UKI_EFI_DIR:-/boot/efi/EFI}
default_signed_image=${UKI_SIGNED_IMAGE:-$efi_dir/linux-signed.efi}

if [ "$lockdown_override_set" -eq 1 ]; then
	lockdown_mode=$lockdown_override
else
	lockdown_mode=${UKI_LOCKDOWN_MODE:-confidentiality}
fi

if [ "$emergency_override_set" -eq 1 ]; then
	allow_emergency_shell=$emergency_override
else
	allow_emergency_shell=${UKI_ALLOW_EMERGENCY_SHELL:-0}
fi

kver=${1:-}
kernel=${2:-}
initrd=${3:-}

derive_initrd_name() {
	kname=$1
	case "$kname" in
		vmlinuz*) printf 'initrd.img%s\n' "${kname#vmlinuz}" ;;
		*) return 1 ;;
	esac
}

build_target() {
	build_kernel=$1
	build_initrd=$2
	build_signed=$3
	build_unsigned="${build_signed%.efi}-unsigned.efi"
	if [ "$allow_emergency_shell" -eq 1 ]; then
		UKI_SIGNED_IMAGE="$build_signed" UKI_UNSIGNED_IMAGE="$build_unsigned" \
			"$ukibuild" --allow-emergency-shell --lockdown="$lockdown_mode" \
			"$build_kernel" "$build_initrd" "$default_key" "$default_cert"
	else
		UKI_SIGNED_IMAGE="$build_signed" UKI_UNSIGNED_IMAGE="$build_unsigned" \
			"$ukibuild" --disable-emergency-shell --lockdown="$lockdown_mode" \
			"$build_kernel" "$build_initrd" "$default_key" "$default_cert"
	fi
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
	if [ -n "$kernel" ] && [ -n "$initrd" ]; then
		return 0
	fi

	if [ -n "$kver" ]; then
		k_guess=/boot/vmlinuz-$kver
		i_guess=/boot/initrd.img-$kver
		if [ -f "$k_guess" ] && [ -f "$i_guess" ]; then
			kernel="$k_guess"
			initrd="$i_guess"
			return 0
		fi
	fi

	pair="$(find_latest_pair || true)"
	[ -n "$pair" ] || return 1
	kernel=$(printf '%s\n' "$pair" | sed -n '1p')
	initrd=$(printf '%s\n' "$pair" | sed -n '2p')
}

[ -x "$ukibuild" ] || { echo "uki-refresh: UKI build script not found: $ukibuild" >&2; exit 0; }
[ -x "$ukiinstall" ] || { echo "uki-refresh: UKI install script not found: $ukiinstall" >&2; exit 0; }
[ -f "$default_key" ] || { echo "uki-refresh: signing key missing: $default_key" >&2; exit 0; }
[ -f "$default_cert" ] || { echo "uki-refresh: signing cert missing: $default_cert" >&2; exit 0; }

case "$lockdown_mode" in
	none|integrity|confidentiality)
		;;
	*)
		echo "uki-refresh: invalid UKI_LOCKDOWN_MODE: $lockdown_mode" >&2
		exit 0
		;;
esac

case "$allow_emergency_shell" in
	0|1)
		;;
	*)
		echo "uki-refresh: UKI_ALLOW_EMERGENCY_SHELL must be 0 or 1" >&2
		exit 0
		;;
esac

case "$install_model" in
	single|dual|rolling)
		;;
	*)
		echo "uki-refresh: invalid UKI_INSTALL_MODEL: $install_model" >&2
		exit 0
		;;
esac

mkdir -p "$(dirname "$lock_file")"
exec 9>"$lock_file"
if ! flock -n 9; then
	echo "uki-refresh: another build is already running, skipping" >&2
	exit 0
fi

if [ "$install_model" = "dual" ]; then
	current_kernel="$kernel_boot_dir/$dual_current_file"
	old_kernel="$kernel_boot_dir/$dual_old_file"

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

	current_signed="$efi_dir/$dual_current_file"
	old_signed="$efi_dir/$dual_old_file"

	[ -f "$current_kernel" ] || { echo "uki-refresh: dual current kernel missing: $current_kernel" >&2; exit 0; }
	[ -f "$current_initrd" ] || { echo "uki-refresh: dual current initrd missing: $current_initrd" >&2; exit 0; }
	build_target "$current_kernel" "$current_initrd" "$current_signed"

	if [ -f "$old_kernel" ] && [ -f "$old_initrd" ]; then
		if [ ! -f "$old_signed" ]; then
			build_target "$old_kernel" "$old_initrd" "$old_signed"
		fi
	fi
else
	resolve_pair || { echo "uki-refresh: could not resolve kernel/initrd pair" >&2; exit 0; }
	[ -f "$kernel" ] || { echo "uki-refresh: kernel missing: $kernel" >&2; exit 0; }
	[ -f "$initrd" ] || { echo "uki-refresh: initrd missing: $initrd" >&2; exit 0; }
	build_target "$kernel" "$initrd" "$default_signed_image"
fi

"$ukiinstall"
