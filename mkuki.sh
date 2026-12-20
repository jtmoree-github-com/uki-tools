#!/bin/sh
set -eu

# mkuki.sh workflow
#
# 1) Validate input and signing material
#    - Uses /boot/vmlinuz and /boot/initrd.img by default.
#    - Uses explicit key/cert paths if provided, otherwise defaults to
#      MOK_KEY_PATH/MOK_CERT_PATH or
#      /root/secureboot/keys/MOK.key and /root/secureboot/keys/MOK.crt.
#    - Ensures cert is DER X.509 and derives a PEM sibling for sbsign.
#
# 2) Build UKI image
#    - Uses ukify to combine kernel + initrd + current kernel cmdline into
#      an unsigned EFI binary at /boot/efi/EFI/Linux/linux-unsigned.efi.
#    - Adds hardened defaults to the UKI command line:
#      systemd.emergency_shell=0 and lockdown=confidentiality.
#    - Supports --allow-emergency-shell and --lockdown=none|integrity|confidentiality.
#
# 3) Sign and rotate outputs
#    - Rotates existing signed image to linux-signed-old.efi.
#    - Signs unsigned image with sbsign into linux-signed.efi.
#
# 4) Ensure boot entry exists
#    - Creates a persistent "UKI Direct" EFI boot entry only if missing.

img=/boot/efi/EFI/Linux/linux-unsigned.efi
simg=/boot/efi/EFI/Linux/linux-signed.efi
simgold=/boot/efi/EFI/Linux/linux-signed-old.efi
loader_path='\EFI\Linux\linux-signed.efi'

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

default_key=${MOK_KEY_PATH:-/root/secureboot/keys/MOK.key}
default_cert=${MOK_CERT_PATH:-/root/secureboot/keys/MOK.crt}
default_key_dir=${MOK_KEY_DIR:-$(dirname "$default_key")}

usage() {
	echo "usage: $0 [options] [kernel initrd] [key cert]" >&2
	echo "options:" >&2
	echo "  --kernel=PATH                Kernel path (default: /boot/vmlinuz)" >&2
	echo "  --initrd=PATH                Initrd path (default: /boot/initrd.img)" >&2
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

kernel=${kernel:-/boot/vmlinuz}
initrd=${initrd:-/boot/initrd.img}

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

# Resolve the EFI partition backing /boot/efi (for efibootmgr --create).
# This shows the partition (e.g., /dev/nvme0n1p1).
DF_OUT=$(df --output=source /boot/efi | tail -1)

# lsblk returns a bare name (e.g. nvme0n1); prepend /dev/ for efibootmgr.
DISK=/dev/$(lsblk -no PKNAME "$DF_OUT")

# This extracts the specific partition number
PART=$(lsblk -no PARTN "$DF_OUT")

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

if ! openssl x509 -in "$cert" -inform DER -noout >/dev/null 2>&1; then
	echo "error: cert must be DER X.509: $cert" >&2
	echo "hint: pass the DER cert (for example MOK.crt), not a PEM file" >&2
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
# sbsign expects PEM cert input, so derive sibling path from DER cert name.
sign_cert_pem="${cert%.*}.pem"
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
	# Keep a rollback target before replacing the active signed UKI.
	if [ -f "$simg" ]; then
		mv -f "$simg" "$simgold"
	fi
	sbsign --key "$sign_key" --cert "$sign_cert" --output "$simg" "$img"
	# Avoid duplicate NVRAM entries by only creating when absent.
	if ! efibootmgr | grep -Fq "UKI Direct"; then
		efibootmgr --create \
			--disk "$DISK" \
			--part "$PART" \
			--label "UKI Direct" \
			--loader "$loader_path" \
			--unicode
	fi
fi
