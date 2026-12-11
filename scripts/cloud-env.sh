# The environment of a shell of a session (docs/hosted-sessions.md). Load
# it in each new shell, from any directory:
#
#   . ./scripts/cloud-env.sh
#
# It puts the user tools on PATH ($HOME/.local/bin and
# the bin of CARGO_HOME), and gives cargo the limits of AGENTS.md, section
# 7, and docs/maintenance.md, "Rules of the work": 4 jobs (fewer on a
# host with fewer CPUs), and no incremental data (it fills the disk while
# agents build). A value that is
# set already stays. The Claude Code hook (.claude/session-start.sh) loads
# it for each shell command of the session through CLAUDE_ENV_FILE.
# shellcheck shell=sh
# The session bootstrap can use a checkout-local Rust. Expose it to later
# shells without modifying a login file, or loading a distribution profile.
_podos_root=$(git rev-parse --show-toplevel 2>/dev/null || :)
if [ -n "$_podos_root" ]; then
    _podos_profile=${PODOS_PROFILE_WORK:-$_podos_root/.work/profiles}
    if [ -x "$_podos_profile/rust/bin/rustup" ] && [ -z "${CARGO_HOME:-}" ]; then
        CARGO_HOME=$_podos_profile/rust
        RUSTUP_HOME=$_podos_profile/rustup
        export CARGO_HOME RUSTUP_HOME
    fi
    unset _podos_profile
fi
unset _podos_root
case ":$PATH:" in
    *":${CARGO_HOME:-$HOME/.cargo}/bin:"*) ;;
    *) PATH=${CARGO_HOME:-$HOME/.cargo}/bin:$PATH ;;
esac
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) PATH=$HOME/.local/bin:$PATH ;;
esac
if [ -z "${CARGO_BUILD_JOBS:-}" ]; then
    case "$(nproc 2> /dev/null)" in
        1 | 2 | 3) CARGO_BUILD_JOBS=$(nproc) ;;
        *) CARGO_BUILD_JOBS=4 ;;
    esac
fi
: "${CARGO_INCREMENTAL:=0}"
export PATH CARGO_BUILD_JOBS CARGO_INCREMENTAL
