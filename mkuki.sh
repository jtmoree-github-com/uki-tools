#!/bin/sh
set -eu

# mkuki.sh workflow
#
# 1) Validate input and signing material
#    - Requires kernel and initrd paths.
#    - Uses explicit key/cert paths if provided, otherwise defaults to
#      /root/secureboot/keys/MOK.key and /root/secureboot/keys/MOK.crt.
#    - Ensures cert is DER X.509 and matching PEM sibling exists for sbsign.
#
# 2) Build UKI image
#    - Uses ukify to combine kernel + initrd + current kernel cmdline into
#      an unsigned EFI binary at /boot/efi/EFI/Linux/linux-unsigned.efi.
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
default_key_dir=/root/secureboot/keys
default_key=/root/secureboot/keys/MOK.key
default_cert=/root/secureboot/keys/MOK.crt
loader_path='\EFI\Linux\linux-signed.efi'

kernel=${1:-}
initrd=${2:-}
key=${3:-}
cert=${4:-}

if [ -z "$kernel" ] || [ -z "$initrd" ]; then
	echo "usage: $0 <kernel> <initrd> [key cert]" >&2
	exit 1
fi

# Resolve bare names to /boot/<name> when not given as paths.
[ -e "$kernel" ] || kernel="/boot/$kernel"
[ -e "$initrd" ] || initrd="/boot/$initrd"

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
[ -f "$sign_cert_pem" ] || { echo "error: PEM cert missing for signing: $sign_cert_pem" >&2; echo "hint: run mok-manage.sh import $cert to regenerate PEM" >&2; exit 1; }
[ -s "$sign_cert_pem" ] || { echo "error: PEM cert is empty: $sign_cert_pem" >&2; exit 1; }
if ! openssl x509 -in "$sign_cert_pem" -inform PEM -noout >/dev/null 2>&1; then
	echo "error: PEM cert is invalid: $sign_cert_pem" >&2
	echo "hint: run mok-manage.sh import $cert to regenerate PEM" >&2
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

ukify build --linux="$kernel" --initrd="$initrd" --cmdline="$(cat /proc/cmdline)" --output="$img"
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
