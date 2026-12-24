# shellcheck shell=bash
# Load the bash completion once for each login. The file bash_completion.sh
# of the package and the ~/.bashrc of Debian each read the whole library, a
# tenth of the instructions of a login. Where ~/.bashrc does it, this mark
# makes bash_completion.sh do nothing.
if [ -n "${BASH_VERSION-}" ] && [ -n "${PS1-}" ] && [ -z "${BASH_COMPLETION_VERSINFO-}" ] && [ -r "$HOME/.bashrc" ]; then
	case $(<"$HOME/.bashrc") in *bash-completion/bash_completion*) BASH_COMPLETION_VERSINFO=later ;; esac
fi
