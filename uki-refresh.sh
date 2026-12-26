#!/bin/sh
set -eu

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
[ -r "$kernel_pair_lib" ] || { echo "uki-refresh: kernel pair resolver not found" >&2; exit 1; }
# shellcheck source=/dev/null
. "$kernel_pair_lib"

sync_override_set=0
if [ "${UKI_SYNC_BIN+x}" = x ]; then
	sync_override_set=1
	sync_override=$UKI_SYNC_BIN
fi

rolling_override_set=0
if [ "${UKI_ROLLING_BIN+x}" = x ]; then
	rolling_override_set=1
	rolling_override=$UKI_ROLLING_BIN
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

if [ "$sync_override_set" -eq 1 ]; then
	UKI_SYNC_BIN=$sync_override
fi
if [ "$rolling_override_set" -eq 1 ]; then
	UKI_ROLLING_BIN=$rolling_override
fi
if [ "$lock_override_set" -eq 1 ]; then
	UKI_LOCK_FILE=$lock_override
fi

ukisync=${UKI_SYNC_BIN:-/usr/sbin/uki-sync.sh}
ukirolling=${UKI_ROLLING_BIN:-/usr/sbin/uki-rolling.sh}
install_model=${UKI_INSTALL_MODEL:-sync}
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

[ -x "$ukisync" ] || { echo "uki-refresh: UKI sync script not found: $ukisync" >&2; exit 0; }
[ -x "$ukirolling" ] || { echo "uki-refresh: UKI rolling script not found: $ukirolling" >&2; exit 0; }

mkdir -p "$(dirname "$lock_file")"
exec 9>"$lock_file"
if ! flock -n 9; then
	echo "uki-refresh: another build is already running, skipping" >&2
	exit 0
fi

case "$install_model" in
	sync|rolling)
		;;
	*)
		echo "uki-refresh: invalid UKI_INSTALL_MODEL=$install_model (expected sync or rolling)" >&2
		exit 1
		;;
esac

if [ "$install_model" = "sync" ]; then
	"$ukisync"
	exit 0
fi

if [ "$refresh_all_kvers" != "1" ]; then
	default_kernel=$(readlink -f /boot/vmlinuz 2>/dev/null || true)
	default_initrd=$(uki_resolve_existing_file /boot/initrd.img || uki_resolve_existing_file /boot/initramfs.img || true)
	if [ -z "$default_initrd" ] && [ -n "$default_kernel" ]; then
		default_kver=$(uki_kernel_to_kver "$default_kernel" || true)
		if [ -n "$default_kver" ]; then
			default_initrd=$(uki_resolve_initrd_for_kver "$default_kver" || true)
		fi
	fi

	case "$kver" in
		'')
			;;
		all)
			echo "uki-refresh: skipping aggregate kver=all hook invocation (set UKI_REFRESH_ALL_KVERS=1 to process all versions)" >&2
			exit 0
			;;
		*)
			target_pair=$(uki_resolve_pair_for_kver "$kver" || true)
			target_kernel=$(printf '%s\n' "$target_pair" | sed -n '1p')
			target_initrd=$(printf '%s\n' "$target_pair" | sed -n '2p')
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

set -- "$ukirolling"
[ -n "$kver" ] && set -- "$@" --kver "$kver"
[ -n "$kernel" ] && set -- "$@" --kernel "$kernel"
[ -n "$initrd" ] && set -- "$@" --initrd "$initrd"

"$@"
