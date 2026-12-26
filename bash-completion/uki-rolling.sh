_uki_rolling()
{
	local cur prev
	COMPREPLY=()
	cur=${COMP_WORDS[COMP_CWORD]}
	prev=${COMP_WORDS[COMP_CWORD-1]}

	case "$prev" in
		--signed-image|--kernel|--initrd|--loader-path|--disk)
			_filedir
			return
			;;
		--kver)
			local kvers=()
			local kernel
			for kernel in /boot/vmlinuz-*; do
				[ -e "$kernel" ] || continue
				kvers+=( "${kernel#/boot/vmlinuz-}" )
			done
			local mod_kernel
			local mod_ver
			for mod_kernel in /usr/lib/modules/*/vmlinuz; do
				[ -e "$mod_kernel" ] || continue
				mod_ver=${mod_kernel#/usr/lib/modules/}
				mod_ver=${mod_ver%/vmlinuz}
				kvers+=( "$mod_ver" )
			done
			COMPREPLY=( $(compgen -W "${kvers[*]}" -- "$cur") )
			return
			;;
		--label|--part|--keep-count)
			return
			;;
		--marker-mode)
			COMPREPLY=( $(compgen -W "timestamp counter" -- "$cur") )
			return
			;;
	esac

	case "$cur" in
		--signed-image=*|--kernel=*|--initrd=*|--loader-path=*|--disk=*)
			_filedir "${cur#*=}"
			if [ "${#COMPREPLY[@]}" -gt 0 ]; then
				local prefix=${cur%%=*}=
				COMPREPLY=( ${COMPREPLY[@]/#/$prefix} )
			fi
			return
			;;
		--*=*)
			return
			;;
		--*)
			COMPREPLY=( $(compgen -W \
				"--signed-image --label --loader-path --disk --part --kernel --initrd --kver --keep-count --marker-mode --dry-run" \
				-- "$cur") )
			return
			;;
	esac

	_filedir
}
complete -F _uki_rolling uki-rolling.sh
complete -F _uki_rolling uki-rolling
complete -F _uki_rolling /usr/sbin/uki-rolling.sh
