_uki_sync()
{
	local cur prev
	COMPREPLY=()
	cur=${COMP_WORDS[COMP_CWORD]}
	prev=${COMP_WORDS[COMP_CWORD-1]}

	case "$prev" in
		--disk)
			_filedir
			return
			;;
		--label|--part)
			return
			;;
	esac

	case "$cur" in
		--disk=*)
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
				"--label --disk --part --include-shim --dry-run" \
				-- "$cur") )
			return
			;;
	esac
}
complete -F _uki_sync uki-sync.sh
complete -F _uki_sync uki-sync
complete -F _uki_sync /usr/sbin/uki-sync.sh
