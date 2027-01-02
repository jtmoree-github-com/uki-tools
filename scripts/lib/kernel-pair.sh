#!/bin/sh

uki_kernel_candidates=${UKI_KERNEL_CANDIDATES:-/boot/vmlinuz-__KVER__ /usr/lib/modules/__KVER__/vmlinuz}
uki_initrd_candidates=${UKI_INITRD_CANDIDATES:-/boot/initrd.img-__KVER__ /boot/initramfs-__KVER__.img}
uki_kernel_globs=${UKI_KERNEL_GLOBS:-/boot/vmlinuz-* /usr/lib/modules/*/vmlinuz}

uki_expand_kver_template() {
	template=$1
	kver=$2
	printf '%s\n' "$(printf '%s' "$template" | sed "s|__KVER__|$kver|g; s|{kver}|$kver|g")"
}

uki_resolve_existing_file() {
	path=$1
	resolved=$(readlink -f "$path" 2>/dev/null || true)
	if [ -n "$resolved" ] && [ -f "$resolved" ]; then
		printf '%s\n' "$resolved"
		return 0
	fi
	return 1
}

uki_kernel_to_kver() {
	kernel_path=$1
	kernel_base=$(basename "$kernel_path")
	case "$kernel_base" in
		vmlinuz-*)
			printf '%s\n' "${kernel_base#vmlinuz-}"
			return 0
			;;
	esac
	case "$kernel_path" in
		/usr/lib/modules/*/vmlinuz)
			printf '%s\n' "$(basename "$(dirname "$kernel_path")")"
			return 0
			;;
	esac
	return 1
}

uki_resolve_kernel_for_kver() {
	kver=$1
	for template in $uki_kernel_candidates; do
		candidate=$(uki_expand_kver_template "$template" "$kver")
		if resolved=$(uki_resolve_existing_file "$candidate"); then
			printf '%s\n' "$resolved"
			return 0
		fi
	done
	return 1
}

uki_resolve_initrd_for_kver() {
	kver=$1
	for template in $uki_initrd_candidates; do
		candidate=$(uki_expand_kver_template "$template" "$kver")
		if resolved=$(uki_resolve_existing_file "$candidate"); then
			printf '%s\n' "$resolved"
			return 0
		fi
	done
	return 1
}

uki_resolve_pair_for_kver() {
	kver=$1
	kernel=$(uki_resolve_kernel_for_kver "$kver" || true)
	initrd=$(uki_resolve_initrd_for_kver "$kver" || true)
	if [ -n "$kernel" ] && [ -n "$initrd" ]; then
		printf '%s\n%s\n' "$kernel" "$initrd"
		return 0
	fi
	return 1
}

uki_is_rescue_kernel() {
	kernel_path=$1
	case "$(basename "$kernel_path")" in
		*rescue*) return 0 ;;
	esac
	case "$kernel_path" in
		*/0-rescue-*) return 0 ;;
	esac
	return 1
}

uki_resolve_pair_for_kernel_path() {
	kernel_path=$1
	kver=$(uki_kernel_to_kver "$kernel_path" || true)
	[ -n "$kver" ] || return 1
	initrd=$(uki_resolve_initrd_for_kver "$kver" || true)
	[ -n "$initrd" ] || return 1
	printf '%s\n%s\n' "$kernel_path" "$initrd"
}

uki_find_latest_pair() {
	rescue_pair=""
	ranked_kernels=""

	for pattern in $uki_kernel_globs; do
		for kernel_candidate in $(ls -1 $pattern 2>/dev/null || true); do
			[ -f "$kernel_candidate" ] || continue
			kernel_mtime=$(stat -Lc '%Y' -- "$kernel_candidate" 2>/dev/null || true)
			[ -n "$kernel_mtime" ] || continue
			kver=$(uki_kernel_to_kver "$kernel_candidate" || true)
			[ -n "$kver" ] || kver=$(basename "$kernel_candidate")
			ranked_kernels="${ranked_kernels}${ranked_kernels:+
}$kernel_mtime|$kver|$kernel_candidate"
		done
	done

	# Package kernel mtimes are often copied from upstream build artifacts, so
	# they do not reliably represent installation order. Prefer the semantic
	# kernel version and use mtime only to break otherwise equal versions.
	for ranked_kernel in $(printf '%s\n' "$ranked_kernels" |
		sort -t'|' -k2,2Vr -k1,1nr -k3,3r)
	do
		kernel_mtime=${ranked_kernel%%|*}
		kernel_candidate=${ranked_kernel##*|}
		[ -n "$kernel_candidate" ] || continue
		kver=$(uki_kernel_to_kver "$kernel_candidate" || true)
		if [ -n "$kver" ]; then
			pair=$(uki_resolve_pair_for_kver "$kver" || true)
		else
			pair=$(uki_resolve_pair_for_kernel_path "$kernel_candidate" || true)
		fi
		[ -n "$pair" ] || continue
		if uki_is_rescue_kernel "$kernel_candidate"; then
			if [ -z "$rescue_pair" ]; then
				rescue_pair=$pair
			fi
			continue
		fi
		printf '%s\n' "$pair"
		return 0
	done

	if [ -n "$rescue_pair" ]; then
		printf '%s\n' "$rescue_pair"
		return 0
	fi
	return 1
}

uki_list_all_pairs() {
	seen_kvers=""
	for pattern in $uki_kernel_globs; do
		for kernel_candidate in $(ls -1vr $pattern 2>/dev/null || true); do
			[ -f "$kernel_candidate" ] || continue
			kver=$(uki_kernel_to_kver "$kernel_candidate" || true)
			[ -n "$kver" ] || continue
			case " $seen_kvers " in
				*" $kver "*) continue ;;
			esac
			pair=$(uki_resolve_pair_for_kver "$kver" || true)
			[ -n "$pair" ] || continue
			printf '%s\n' "$pair"
			seen_kvers="$seen_kvers $kver"
		done
	done
}
