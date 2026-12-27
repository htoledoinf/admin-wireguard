# shellcheck shell=bash
# Hook ligero de cobertura Bash basado en BASH_XTRACEFD (compatible con --read-only --cap-drop ALL).

if [[ -n "${WGADMIN_COV_FILE:-}" ]] && [[ "${WGADMIN_COV_ACTIVE:-0}" != "1" ]]; then
    export WGADMIN_COV_ACTIVE=1
    exec 9>>"${WGADMIN_COV_FILE}"
    export BASH_XTRACEFD=9
    export PS4='+COV:${BASH_SOURCE}:${LINENO}:'
    set -x
fi
