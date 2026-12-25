# shellcheck shell=sh
# Tailscale SSH starts a login shell without PAM, which sets the locale and
# /etc/environment (the proxy of the seed) elsewhere.
# It is also a child of tailscaled, with its score of -900: a full memory would
# then end each other program before one of this shell.
{ read -r _podos_oom </proc/$$/oom_score_adj && [ "$_podos_oom" -ge 0 ]; } || echo 0 >/proc/$$/oom_score_adj
unset _podos_oom
[ -n "${LANG:-}" ] || { [ ! -r /etc/default/locale ] || . /etc/default/locale; export LANG; }
[ -n "${https_proxy:-}${SSL_CERT_FILE:-}" ] || [ ! -r /run/podos-vm/environment ] || { set -a; . /run/podos-vm/environment; set +a; }
