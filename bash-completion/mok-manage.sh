_mok_manage()
{
	local cur
	COMPREPLY=()
	cur=${COMP_WORDS[COMP_CWORD]}

	if [ "$COMP_CWORD" -eq 1 ]; then
		COMPREPLY=( $(compgen -W "generate import status" -- "$cur") )
		return
	fi

	_filedir
}
complete -F _mok_manage mok-manage.sh
complete -F _mok_manage mok-manage
complete -F _mok_manage /usr/sbin/mok-manage.sh
