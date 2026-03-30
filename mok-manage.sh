#!/bin/sh
set -eu

# mok-manage.sh workflow
#
# 1) generate [key der_cert [pem_cert]]
#    - Creates a new RSA private key and self-signed DER X.509 certificate.
#    - Derives a PEM certificate from the DER certificate for tooling that
#      expects PEM input.
#
# 2) import [der_cert]
#    - Validates that the DER certificate exists and is parseable.
#    - Refreshes/creates the matching PEM certificate.
#    - Calls mokutil to queue certificate enrollment in MokManager on reboot.
#
# 3) status
#    - Shows Secure Boot state and currently enrolled MOK entries.
#
# Notes:
# - The private key remains on disk and is intended for local UKI signing.
# - Enrollment is completed interactively at next boot in MokManager.

default_key_dir=/root/secureboot/keys
default_key=/root/secureboot/keys/MOK.key
default_der_cert=/root/secureboot/keys/MOK.crt

cmd=${1:-}

usage() {
	echo "usage:" >&2
	echo "  $0 generate [key der_cert [pem_cert]]" >&2
	echo "  $0 import [der_cert]" >&2
	echo "  $0 status" >&2
	exit 1
}

ensure_key_dir() {
	# Keep key material under a root-only directory.
	mkdir -p "$default_key_dir"
	chmod 700 "$default_key_dir"
}

ensure_pem_from_der() {
	der_cert=$1
	pem_cert=$2
	# Export PEM for tools that require PEM while DER is used for MOK import.
	openssl x509 -in "$der_cert" -inform DER -outform PEM -out "$pem_cert"
	chmod 644 "$pem_cert"
}

generate_pair() {
	key=$1
	der_cert=$2
	pem_cert=$3

	ensure_key_dir
	if [ -e "$key" ] || [ -e "$der_cert" ] || [ -e "$pem_cert" ]; then
		# Refuse overwrite to avoid accidental key rotation or data loss.
		echo "error: key or cert already exists" >&2
		echo "key: $key" >&2
		echo "der cert: $der_cert" >&2
		echo "pem cert: $pem_cert" >&2
		exit 1
	fi

	echo "info: generating key at $key"
	echo "info: generating DER certificate at $der_cert"
	openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
	  -keyout "$key" -out "$der_cert" -outform DER \
	  -subj "/CN=My UKI Signing Key/" \
	  -addext "extendedKeyUsage=codeSigning"
	ensure_pem_from_der "$der_cert" "$pem_cert"
	chmod 600 "$key"
	chmod 644 "$der_cert"
}

import_cert() {
	der_cert=$1
	pem_cert=$2

	# Validate certificate shape before calling mokutil.
	[ -f "$der_cert" ] || { echo "error: cert file not found: $der_cert" >&2; exit 1; }
	[ -s "$der_cert" ] || { echo "error: cert file is empty: $der_cert" >&2; exit 1; }
	if ! openssl x509 -in "$der_cert" -inform DER -noout >/dev/null 2>&1; then
		echo "error: cert is not valid DER X.509: $der_cert" >&2
		exit 1
	fi
	ensure_pem_from_der "$der_cert" "$pem_cert"
	printf '%s\n' "Importing MOK certificate. Remember this password for enrolling the key in the MOK list at next boot."
	mokutil --import "$der_cert"
}

status_mok() {
	mokutil --sb-state
	mokutil --list-enrolled
}

case "$cmd" in
	generate)
		[ -n "${5:-}" ] && usage
		key=${2:-$default_key}
		der_cert=${3:-$default_der_cert}
		pem_cert=${4:-${der_cert%.*}.pem}
		generate_pair "$key" "$der_cert" "$pem_cert"
		;;
	import)
		[ -n "${3:-}" ] && usage
		der_cert=${2:-$default_der_cert}
		pem_cert=${der_cert%.*}.pem
		import_cert "$der_cert" "$pem_cert"
		;;
	status)
		if [ -n "${2:-}" ]; then
			usage
		fi
		status_mok
		;;
	*)
		usage
		;;
esac
