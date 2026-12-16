# shellcheck shell=sh
# Tailscale SSH starts a login shell without PAM, which sets the locale elsewhere.
[ -n "${LANG:-}" ] || { [ ! -r /etc/default/locale ] || . /etc/default/locale; export LANG; }
