#!/bin/sh
set -eu

# uki-build.sh workflow
#
# 1) Validate input and signing material
#    - Uses uname -r when available, then the latest kernel by file modification time.
#    - Uses explicit key/cert paths if provided, otherwise defaults to
#      MOK_KEY_PATH/MOK_CERT_PATH or
#      /root/secureboot-keys/MOK.key and /root/secureboot-keys/MOK.crt.
#    - Accepts DER or PEM X.509 cert input and ensures PEM for sbsign.
#
# 2) Build UKI image
#    - Uses ukify to combine kernel + initrd + current kernel cmdline into
#      an unsigned EFI binary at $UKI_EFI_DIR/linux-unsigned.efi.
#    - Adds hardened defaults to the UKI command line:
#      systemd.emergency_shell=0 and lockdown=confidentiality.
#    - Supports --allow-emergency-shell and --lockdown=none|integrity|confidentiality.
#
# 3) Sign output
#    - Signs unsigned image with sbsign into linux-signed.efi.
#
# 4) Produce signed UKI artifact
#    - Does not modify UEFI NVRAM or boot entries.

kernel=
initrd=
key=
cert=

lockdown_mode=confidentiality
allow_emergency_shell=0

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

key_dir_override_set=0
if [ "${MOK_KEY_DIR+x}" = x ]; then
	key_dir_override_set=1
	key_dir_override=$MOK_KEY_DIR
fi

if [ -r /etc/default/uki-tools ]; then
	. /etc/default/uki-tools
fi

if [ "$key_override_set" -eq 1 ]; then
	MOK_KEY_PATH=$key_override
fi
if [ "$cert_override_set" -eq 1 ]; then
	MOK_CERT_PATH=$cert_override
fi
if [ "$key_dir_override_set" -eq 1 ]; then
	MOK_KEY_DIR=$key_dir_override
fi

distro_token=linux
if [ -r /etc/os-release ]; then
	. /etc/os-release
	if [ -n "${ID:-}" ]; then
		distro_token=$ID
	elif [ -n "${ID_LIKE:-}" ]; then
		set -- $ID_LIKE
		[ "$#" -gt 0 ] && distro_token=$1
	fi
fi
distro_token=${UKI_DISTRO_TOKEN:-$distro_token}
distro_token=$(printf '%s' "$distro_token" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/-/g')
[ -n "$distro_token" ] || distro_token=linux

efi_dir=${UKI_EFI_DIR:-/boot/efi/EFI/$distro_token}
img=${UKI_UNSIGNED_IMAGE:-$efi_dir/linux-unsigned.efi}
simg=${UKI_SIGNED_IMAGE:-$efi_dir/linux-signed.efi}

default_key=${MOK_KEY_PATH:-/root/secureboot-keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot-keys/MOK.crt}
default_key_dir=${MOK_KEY_DIR:-$(dirname "$default_key")}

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
	echo "usage: $0 [options] [kernel initrd] [key cert]" >&2
	echo "options:" >&2
	echo "  --kernel=PATH                Kernel path (default: latest resolvable kernel)" >&2
	echo "  --initrd=PATH                Initrd path (default: matching resolvable initrd)" >&2
	echo "  --allow-emergency-shell      Allow systemd emergency shell access" >&2
	echo "  --disable-emergency-shell    Keep systemd emergency shell disabled (default)" >&2
	echo "  --lockdown=MODE              Set lockdown to none, integrity, or confidentiality" >&2
	echo "                               Default: confidentiality" >&2
	exit 1
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--allow-emergency-shell)
			allow_emergency_shell=1
			shift
			;;
		--disable-emergency-shell|--no-emergency-shell)
			allow_emergency_shell=0
			shift
			;;
		--lockdown=*)
			lockdown_mode=${1#--lockdown=}
			shift
			;;
		--lockdown)
			[ "$#" -ge 2 ] || usage
			lockdown_mode=$2
			shift 2
			;;
		--kernel=*)
			kernel=${1#--kernel=}
			shift
			;;
		--kernel)
			[ "$#" -ge 2 ] || usage
			kernel=$2
			shift 2
			;;
		--initrd=*)
			initrd=${1#--initrd=}
			shift
			;;
		--initrd)
			[ "$#" -ge 2 ] || usage
			initrd=$2
			shift 2
			;;
		--)
			shift
			break
			;;
		-*)
			echo "error: unknown option: $1" >&2
			usage
			;;
		*)
			if [ -z "$kernel" ]; then
				kernel=$1
			elif [ -z "$initrd" ]; then
				initrd=$1
			elif [ -z "$key" ]; then
				key=$1
			elif [ -z "$cert" ]; then
				cert=$1
			else
				echo "error: too many positional arguments" >&2
				usage
			fi
			shift
			;;
	esac
done

case "$lockdown_mode" in
	none|integrity|confidentiality)
		;;
	*)
		echo "error: invalid lockdown mode: $lockdown_mode" >&2
		echo "hint: use none, integrity, or confidentiality" >&2
		exit 1
		;;
esac

if [ -z "$kernel" ] && [ -z "$initrd" ]; then
	running_kver=$(uname -r 2>/dev/null || true)
	pair=""
	if [ -n "$running_kver" ]; then
		pair="$(uki_resolve_pair_for_kver "$running_kver" || true)"
	fi
	if [ -z "$pair" ]; then
		pair="$(uki_find_latest_pair || true)"
	fi
	if [ -n "$pair" ]; then
		kernel=$(printf '%s\n' "$pair" | sed -n '1p')
		initrd=$(printf '%s\n' "$pair" | sed -n '2p')
	fi
fi

kernel=${kernel:-}
if [ -z "$initrd" ]; then
	resolved_kernel=$(readlink -f "$kernel" 2>/dev/null || true)
	if [ -n "$resolved_kernel" ]; then
		resolved_kver=$(uki_kernel_to_kver "$resolved_kernel" || true)
		if [ -n "$resolved_kver" ]; then
			initrd=$(uki_resolve_initrd_for_kver "$resolved_kver" || true)
		fi
	fi
fi

# Resolve bare names to /boot/<name> when not given as paths.
case "$kernel" in
	*/*) ;;
	*) [ -e "$kernel" ] || kernel="/boot/$kernel" ;;
esac
case "$initrd" in
	*/*) ;;
	*) [ -e "$initrd" ] || initrd="/boot/$initrd" ;;
esac

[ -f "$kernel" ] || { echo "error: kernel not found: $kernel" >&2; exit 1; }
[ -f "$initrd" ] || { echo "error: initrd not found: $initrd" >&2; exit 1; }

sign_key=""
sign_cert=""
sign_cert_pem=""
using_default_paths=0

# Keep signing material private to this process.
umask 077

if [ -z "$key" ] && [ -z "$cert" ]; then
	# Default to the key/cert lifecycle managed by mok-manage.sh.
	key="$default_key"
	cert="$default_cert"
	using_default_paths=1
elif [ -z "$key" ] || [ -z "$cert" ]; then
	echo "error: key and cert must both be provided" >&2
	exit 1
fi

[ -f "$key" ] || { echo "error: key file not found: $key" >&2; exit 1; }
[ -f "$cert" ] || { echo "error: cert file not found: $cert" >&2; exit 1; }
[ -s "$key" ] || { echo "error: key file is empty: $key" >&2; exit 1; }
[ -s "$cert" ] || { echo "error: cert file is empty: $cert" >&2; exit 1; }

cert_format=""
if openssl x509 -in "$cert" -inform DER -noout >/dev/null 2>&1; then
	cert_format=DER
elif openssl x509 -in "$cert" -inform PEM -noout >/dev/null 2>&1; then
	cert_format=PEM
else
	echo "error: cert must be valid X.509 (DER or PEM): $cert" >&2
	exit 1
fi

if [ "$using_default_paths" -eq 1 ] && [ ! -d "$default_key_dir" ]; then
	echo "error: key directory not found: $default_key_dir" >&2
	echo "hint: run mok-manage.sh generate && mok-manage.sh import first" >&2
	exit 1
fi

if [ "$key" = "$default_key" ]; then
	chmod 600 "$key"
fi
sign_key="$key"
sign_cert_pem="${cert%.*}.pem"
if [ "$cert_format" = "PEM" ]; then
	if ! openssl x509 -in "$cert" -inform PEM -outform PEM -out "$sign_cert_pem" >/dev/null 2>&1; then
		echo "error: failed to normalize PEM cert for signing: $cert" >&2
		exit 1
	fi
	chmod 644 "$sign_cert_pem"
	sign_cert="$sign_cert_pem"
	der_sibling="${cert%.*}.crt"
	if [ ! -s "$der_sibling" ] || ! openssl x509 -in "$der_sibling" -inform DER -noout >/dev/null 2>&1; then
		openssl x509 -in "$cert" -inform PEM -outform DER -out "$der_sibling" >/dev/null 2>&1 || {
			echo "error: failed to create DER cert from PEM cert: $cert" >&2
			exit 1
		}
		chmod 644 "$der_sibling"
	fi
else
	# sbsign expects PEM cert input, so derive sibling path from DER cert name.
	if [ ! -s "$sign_cert_pem" ] || ! openssl x509 -in "$sign_cert_pem" -inform PEM -noout >/dev/null 2>&1; then
		if ! openssl x509 -in "$cert" -inform DER -outform PEM -out "$sign_cert_pem" >/dev/null 2>&1; then
			echo "error: failed to create PEM cert from DER cert: $cert" >&2
			exit 1
		fi
		chmod 644 "$sign_cert_pem"
	fi
	if ! openssl x509 -in "$sign_cert_pem" -inform PEM -noout >/dev/null 2>&1; then
		echo "error: PEM cert is invalid after regeneration: $sign_cert_pem" >&2
		exit 1
	fi
	sign_cert="$sign_cert_pem"
fi

img_dir="$(dirname "$img")"
simg_dir="$(dirname "$simg")"

mkdir -p "$img_dir" "$simg_dir" || {
	echo "error: could not create output directory under /boot/efi (is EFI mounted?)" >&2
	exit 1
}

[ -w "$img_dir" ] || {
	echo "error: output directory is not writable: $img_dir" >&2
	exit 1
}

base_cmdline=$(cat /proc/cmdline)
hardened_cmdline=""

for parameter in $base_cmdline; do
	case "$parameter" in
		lockdown=*|systemd.emergency_shell=*)
			;;
		*)
			hardened_cmdline="${hardened_cmdline:+$hardened_cmdline }$parameter"
			;;
	esac
done

if [ "$allow_emergency_shell" -eq 0 ]; then
	hardened_cmdline="${hardened_cmdline:+$hardened_cmdline }systemd.emergency_shell=0"
fi
hardened_cmdline="${hardened_cmdline:+$hardened_cmdline }lockdown=$lockdown_mode"

ukify build --linux="$kernel" --initrd="$initrd" --cmdline="$hardened_cmdline" --output="$img"
if [ -f "$img" ] ; then
	sbsign --key "$sign_key" --cert "$sign_cert" --output "$simg" "$img"
fi
