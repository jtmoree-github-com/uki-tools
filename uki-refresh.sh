#!/bin/sh
set -eu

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

config_file=/etc/default/uki-tools
hooks_enabled=0
if [ -r "$config_file" ]; then
	. "$config_file"
fi

if [ "$install_override_set" -eq 1 ]; then
	UKI_INSTALL_BIN=$install_override
fi
if [ "$lock_override_set" -eq 1 ]; then
	UKI_LOCK_FILE=$lock_override
fi

ukiinstall=${UKI_INSTALL_BIN:-/usr/sbin/uki-install.sh}
lock_file=${UKI_LOCK_FILE:-/run/lock/uki-tools.lock}

kver=${1:-}
kernel=${2:-}
initrd=${3:-}
refresh_all_kvers=${UKI_REFRESH_ALL_KVERS:-0}

if [ "${UKI_AUTO:-0}" = "1" ]; then
	hooks_enabled=1
fi

if [ "$hooks_enabled" -ne 1 ]; then
	echo "uki-refresh: UKI_AUTO is not 1 in $config_file, skipping" >&2
	exit 0
fi

[ -x "$ukiinstall" ] || { echo "uki-refresh: UKI install script not found: $ukiinstall" >&2; exit 0; }

if [ "$refresh_all_kvers" != "1" ]; then
	default_kernel=$(readlink -f /boot/vmlinuz 2>/dev/null || true)
	default_initrd=$(readlink -f /boot/initrd.img 2>/dev/null || true)

	case "$kver" in
		'')
			;;
		all)
			echo "uki-refresh: skipping aggregate kver=all hook invocation (set UKI_REFRESH_ALL_KVERS=1 to process all versions)" >&2
			exit 0
			;;
		*)
			target_kernel=$(readlink -f "/boot/vmlinuz-$kver" 2>/dev/null || true)
			target_initrd=$(readlink -f "/boot/initrd.img-$kver" 2>/dev/null || true)
			if [ -n "$default_kernel" ] && [ -n "$target_kernel" ] && [ "$target_kernel" != "$default_kernel" ]; then
				echo "uki-refresh: skipping non-default kernel $kver (set UKI_REFRESH_ALL_KVERS=1 to process all versions)" >&2
				exit 0
			fi
			if [ -n "$default_initrd" ] && [ -n "$target_initrd" ] && [ "$target_initrd" != "$default_initrd" ]; then
				echo "uki-refresh: skipping non-default initrd $kver (set UKI_REFRESH_ALL_KVERS=1 to process all versions)" >&2
				exit 0
			fi
			;;
	esac
fi

mkdir -p "$(dirname "$lock_file")"
exec 9>"$lock_file"
if ! flock -n 9; then
	echo "uki-refresh: another build is already running, skipping" >&2
	exit 0
fi

set -- "$ukiinstall"
[ -n "$kver" ] && set -- "$@" --kver "$kver"
[ -n "$kernel" ] && set -- "$@" --kernel "$kernel"
[ -n "$initrd" ] && set -- "$@" --initrd "$initrd"

"$@"
