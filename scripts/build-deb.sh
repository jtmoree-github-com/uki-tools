#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

cd "$PROJECT_ROOT"

BUMP_MODE="${1:-}"

normalize_debian_staging_permissions() {
	local path
	for path in debian/uki-tools debian/tmp; do
		if [ -e "$path" ]; then
			chmod -R u+rwX "$path"
		fi
	done
}

clean_build_artifacts() {
	echo "Cleaning generated Debian build artifacts"
	normalize_debian_staging_permissions
	rm -rf debian/.debhelper
	rm -rf debian/uki-tools
	rm -f debian/debhelper-build-stamp
	rm -f debian/files

	# Remove package outputs generated next to the project directory.
	rm -f "$(dirname "$PROJECT_ROOT")"/uki-tools_*.deb
	rm -f "$(dirname "$PROJECT_ROOT")"/uki-tools_*.buildinfo
	rm -f "$(dirname "$PROJECT_ROOT")"/uki-tools_*.changes
}

case "$BUMP_MODE" in
	"" )
		;;
	clean|--clean)
		clean_build_artifacts
		exit 0
		;;
	bump|--bump)
		# Increment patch version in debian/changelog when explicitly requested.
		CL="debian/changelog"
		cur="$(head -1 "$CL" | sed -n 's/.*(\([^)]*\)).*/\1/p')"
		major="${cur%%.*}"
		rest="${cur#*.}"
		minor="${rest%%.*}"
		patch="${rest#*.}"
		patch=$(( patch + 1 ))
		new="${major}.${minor}.${patch}"
		sed -i "1s/($cur)/($new)/" "$CL"
		echo "Version: $cur -> $new"
		;;
	*)
		echo "Usage: $0 [bump|--bump|clean|--clean]" >&2
		exit 2
		;;
esac

if [ -z "$BUMP_MODE" ]; then
	cur="$(head -1 debian/changelog | sed -n 's/.*(\([^)]*\)).*/\1/p')"
	echo "Version unchanged: $cur"
fi

normalize_debian_staging_permissions

echo "[1/2] Building package"
dpkg-buildpackage -us -uc -b

echo "[2/2] Artifacts"
ls -1 "$(dirname "$PROJECT_ROOT")"/uki-tools_* || true
