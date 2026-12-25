_uki_install()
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
		--model)
			COMPREPLY=( $(compgen -W "dual rolling" -- "$cur") )
			return
			;;
		--kver)
			local kvers=()
			local kernel
			for kernel in /boot/vmlinuz-*; do
				[ -e "$kernel" ] || continue
				kvers+=( "${kernel#/boot/vmlinuz-}" )
			done
			COMPREPLY=( $(compgen -W "${kvers[*]}" -- "$cur") )
			return
			;;
		--label|--part|--keep-count)
			return
			;;
	esac

	case "$cur" in
		--model=*)
			COMPREPLY=( $(compgen -W "dual rolling" -- "${cur#*=}") )
			COMPREPLY=( ${COMPREPLY[@]/#/--model=} )
			return
			;;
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
				"--signed-image --model --label --loader-path --disk --part --kernel --initrd --kver --keep-count --dry-run" \
				-- "$cur") )
			return
			;;
	esac

	_filedir
}
complete -F _uki_install uki-install.sh
complete -F _uki_install uki-install
complete -F _uki_install /usr/sbin/uki-install.sh
