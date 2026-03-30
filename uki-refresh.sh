#!/bin/sh
set -eu

mkuki=${MKUKI_BIN:-/usr/sbin/mkuki.sh}
lock_file=${UKI_LOCK_FILE:-/run/lock/luks-root-smartcard-uki.lock}
default_key=${MOK_KEY_PATH:-/root/secureboot/keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot/keys/MOK.crt}

kver=${1:-}
kernel=${2:-}
initrd=${3:-}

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

[ -x "$mkuki" ] || { echo "uki-refresh: mkuki script not found: $mkuki" >&2; exit 0; }
[ -f "$default_key" ] || { echo "uki-refresh: signing key missing: $default_key" >&2; exit 0; }
[ -f "$default_cert" ] || { echo "uki-refresh: signing cert missing: $default_cert" >&2; exit 0; }

resolve_pair || { echo "uki-refresh: could not resolve kernel/initrd pair" >&2; exit 0; }

[ -f "$kernel" ] || { echo "uki-refresh: kernel missing: $kernel" >&2; exit 0; }
[ -f "$initrd" ] || { echo "uki-refresh: initrd missing: $initrd" >&2; exit 0; }

mkdir -p "$(dirname "$lock_file")"
exec 9>"$lock_file"
if ! flock -n 9; then
	echo "uki-refresh: another build is already running, skipping" >&2
	exit 0
fi

"$mkuki" "$kernel" "$initrd" "$default_key" "$default_cert"
