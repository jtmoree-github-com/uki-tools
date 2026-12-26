#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

cd "$PROJECT_ROOT"

BUMP_MODE="${1:-}"
TOPDIR="$PROJECT_ROOT/.rpmbuild"
SPECDIR="$TOPDIR/SPECS"
SRCDIR="$TOPDIR/SOURCES"
RPMDIR="$TOPDIR/RPMS"
SRPMDIR="$TOPDIR/SRPMS"
BUILDOUTDIR="$TOPDIR/BUILD"
SPEC_TEMPLATE="$PROJECT_ROOT/packaging/rpm/uki-tools.spec.in"

clean_build_artifacts() {
	echo "Cleaning generated RPM build artifacts"
	rm -rf "$TOPDIR"
}

case "$BUMP_MODE" in
	"" )
		;;
	clean|--clean)
		clean_build_artifacts
		exit 0
		;;
	bump|--bump)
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

version="$(head -1 debian/changelog | sed -n 's/.*(\([^)]*\)).*/\1/p')"
if [ -z "$version" ]; then
	echo "error: unable to parse version from debian/changelog" >&2
	exit 1
fi

if [ "$BUMP_MODE" = "" ]; then
	echo "Version unchanged: $version"
fi

[ -f "$SPEC_TEMPLATE" ] || { echo "error: missing spec template: $SPEC_TEMPLATE" >&2; exit 1; }
if ! command -v rpmbuild >/dev/null 2>&1; then
	echo "error: rpmbuild is required but was not found in PATH" >&2
	echo "hint: install rpm-build (for example: sudo dnf install rpm-build)" >&2
	exit 1
fi

mkdir -p "$SPECDIR" "$SRCDIR" "$RPMDIR" "$SRPMDIR" "$BUILDOUTDIR"

spec_file="$SPECDIR/uki-tools.spec"
source_tar="$SRCDIR/uki-tools-$version.tar.gz"

sed "s/@VERSION@/$version/g" "$SPEC_TEMPLATE" > "$spec_file"

echo "[1/3] Building source tarball"
tar -C "$PROJECT_ROOT" \
	--exclude-vcs \
	--exclude='.rpmbuild' \
	--exclude='*.deb' \
	--exclude='*.buildinfo' \
	--exclude='*.changes' \
	--exclude='*.build' \
	--exclude='*.dsc' \
	--exclude='*.tar.xz' \
	--exclude='*.tar.gz' \
	--exclude='*.rpm' \
	--transform "s,^\.,uki-tools-$version," \
	-czf "$source_tar" .

echo "[2/3] Building RPM"
rpmbuild --define "_topdir $TOPDIR" -ba "$spec_file"

echo "[3/3] Artifacts"
find "$RPMDIR" "$SRPMDIR" -type f \( -name '*.rpm' -o -name '*.src.rpm' \) -print | sort
