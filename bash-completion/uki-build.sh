_uki_build()
{
	local cur prev
	COMPREPLY=()
	cur=${COMP_WORDS[COMP_CWORD]}
	prev=${COMP_WORDS[COMP_CWORD-1]}

	case "$prev" in
		--kernel|--initrd)
			_filedir
			return
			;;
		--lockdown)
			COMPREPLY=( $(compgen -W "none integrity confidentiality" -- "$cur") )
			return
			;;
	esac

	case "$cur" in
		--lockdown=*)
			COMPREPLY=( $(compgen -W "none integrity confidentiality" -- "${cur#*=}") )
			COMPREPLY=( ${COMPREPLY[@]/#/--lockdown=} )
			return
			;;
		--kernel=*|--initrd=*)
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
				"--kernel --initrd --allow-emergency-shell --disable-emergency-shell --no-emergency-shell --lockdown" \
				-- "$cur") )
			return
			;;
	esac

	_filedir
}
complete -F _uki_build uki-build.sh
complete -F _uki_build uki-build
complete -F _uki_build /usr/sbin/uki-build.sh
