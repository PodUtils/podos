# shellcheck shell=sh
# Tailscale SSH starts a login shell without PAM, which sets the locale and
# /etc/environment (the proxy of the seed) elsewhere.
[ -n "${LANG:-}" ] || { [ ! -r /etc/default/locale ] || . /etc/default/locale; export LANG; }
[ -n "${https_proxy:-}${SSL_CERT_FILE:-}" ] || [ ! -r /run/podos-vm/environment ] || { set -a; . /run/podos-vm/environment; set +a; }
