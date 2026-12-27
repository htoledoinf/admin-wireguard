# shellcheck shell=bash
# Helpers y mocks deterministas para las pruebas bats-core de admin-wireguard.

PROJECT_ROOT="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"

# Claves WireGuard sintéticas de prueba (44 chars Base64 terminados en '=', NO reales)
TEST_PRIV_KEY_A="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
TEST_PUB_KEY_A="BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB="
TEST_PRIV_KEY_B="CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC="
TEST_PUB_KEY_B="DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD="
TEST_PSK_A="EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE="

setup_test_env() {
    TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/wgadmin_test.XXXXXX")"
    export HOME="${TEST_TMP}/home"
    mkdir -p "${HOME}" "${TEST_TMP}/etc_wireguard" "${TEST_TMP}/state" "${TEST_TMP}/mocks" "${TEST_TMP}/mock_state"
    chmod 700 "${TEST_TMP}/etc_wireguard" "${TEST_TMP}/state"

    export WGADMIN_ROOT="${PROJECT_ROOT}"
    export WGADMIN_ENV="dev"
    export WGADMIN_WG_DIR="${TEST_TMP}/etc_wireguard"
    export WGADMIN_STATE_BASE="${TEST_TMP}/state"
    export WGADMIN_STATE_DIR="${TEST_TMP}/state/dev"
    export WGADMIN_LOG_DIR="${TEST_TMP}/state/dev/logs"
    export WGADMIN_BACKUP_DIR="${TEST_TMP}/state/dev/backups"
    export WGADMIN_NO_SUDO="1"
    export WGADMIN_NO_COLOR="1"
    export WGADMIN_NO_CLEAR="1"
    export WGADMIN_NO_PAUSE="1"

    export MOCK_STATE_DIR="${TEST_TMP}/mock_state"
    : > "${MOCK_STATE_DIR}/active_ifaces"
    : > "${MOCK_STATE_DIR}/sudo_calls"
    : > "${MOCK_STATE_DIR}/journal_lines"
    : > "${MOCK_STATE_DIR}/dmesg_lines"

    create_mocks "${TEST_TMP}/mocks"

    export WG_BIN="${TEST_TMP}/mocks/wg"
    export WG_QUICK_BIN="${TEST_TMP}/mocks/wg-quick"
    export IP_BIN="${TEST_TMP}/mocks/ip"
    export JOURNALCTL_BIN="${TEST_TMP}/mocks/journalctl"
    export DMESG_BIN="${TEST_TMP}/mocks/dmesg"
    export SUDO_BIN="${TEST_TMP}/mocks/sudo"
    export OPENSSL_BIN="openssl"

    if [[ -n "${WGADMIN_COV_FILE:-}" ]]; then
        export BASH_ENV="${PROJECT_ROOT}/tests/helpers/cov_hook.bash"
    fi
}

teardown_test_env() {
    if [[ -n "${TEST_TMP:-}" && -d "${TEST_TMP}" ]]; then
        rm -rf "${TEST_TMP}"
    fi
}

load_all_libs() {
    # shellcheck source=lib/config.sh
    source "${WGADMIN_ROOT}/lib/config.sh"
    # shellcheck source=lib/ui.sh
    source "${WGADMIN_ROOT}/lib/ui.sh"
    # shellcheck source=lib/security.sh
    source "${WGADMIN_ROOT}/lib/security.sh"
    # shellcheck source=lib/browser.sh
    source "${WGADMIN_ROOT}/lib/browser.sh"
    # shellcheck source=lib/logs.sh
    source "${WGADMIN_ROOT}/lib/logs.sh"
    # shellcheck source=lib/wireguard.sh
    source "${WGADMIN_ROOT}/lib/wireguard.sh"
    # shellcheck source=lib/profiles.sh
    source "${WGADMIN_ROOT}/lib/profiles.sh"
    # shellcheck source=lib/transfer.sh
    source "${WGADMIN_ROOT}/lib/transfer.sh"

    if [[ -n "${WGADMIN_COV_FILE:-}" ]]; then
        # Activar trazado de cobertura también para llamadas directas a funciones cargadas
        exec 9>>"${WGADMIN_COV_FILE}"
        export BASH_XTRACEFD=9
        export PS4='+COV:${BASH_SOURCE}:${LINENO}:'
        set -x
    fi
}

create_sample_conf() {
    local name="$1"
    local allowed="${2:-0.0.0.0/0, ::/0}"
    local endpoint="${3:-vpn.example.test:51820}"
    local priv="${4:-${TEST_PRIV_KEY_A}}"
    local pub="${5:-${TEST_PUB_KEY_A}}"
    local target="${WGADMIN_WG_DIR}/${name}.conf"
    cat > "${target}" <<EOF
[Interface]
PrivateKey = ${priv}
Address = 10.10.0.2/32
DNS = 1.1.1.1

[Peer]
PublicKey = ${pub}
Endpoint = ${endpoint}
AllowedIPs = ${allowed}
PersistentKeepalive = 25
EOF
    chmod 600 "${target}"
}

create_mocks() {
    local mdir="$1"

    cat > "${mdir}/wg" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    genkey)
        printf 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\n'
        ;;
    pubkey)
        cat >/dev/null
        printf 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=\n'
        ;;
    show)
        if [[ "${2:-}" == "interfaces" ]]; then
            if [[ -s "${MOCK_STATE_DIR}/active_ifaces" ]]; then
                paste -sd ' ' "${MOCK_STATE_DIR}/active_ifaces"
            fi
        elif [[ "${3:-}" == "dump" ]]; then
            local_iface="${2:-}"
            if grep -qxF "${local_iface}" "${MOCK_STATE_DIR}/active_ifaces" 2>/dev/null; then
                now_ts="$(date +%s)"
                hs_ts=$(( now_ts - 42 ))
                printf 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\tBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=\t51820\toff\n'
                printf 'DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD=\t(none)\t198.51.100.10:51820\t0.0.0.0/0\t%s\t1048576\t524288\t25\n' "${hs_ts}"
            else
                exit 1
            fi
        fi
        ;;
    *)
        exit 0
        ;;
esac
EOF

    cat > "${mdir}/wg-quick" <<'EOF'
#!/usr/bin/env bash
action="${1:-}"
target="${2:-}"
base="$(basename -- "${target}")"
iface="${base%.conf}"

if [[ "${MOCK_WG_QUICK_FAIL:-0}" == "1" ]]; then
    printf 'RTNETLINK answers: File exists (conflict on %s)\n' "${iface}" >&2
    exit 1
fi

case "${action}" in
    up)
        printf '[#] ip link add %s type wireguard\n' "${iface}"
        printf '[#] wg setconf %s /dev/fd/63\n' "${iface}"
        if ! grep -qxF "${iface}" "${MOCK_STATE_DIR}/active_ifaces" 2>/dev/null; then
            printf '%s\n' "${iface}" >> "${MOCK_STATE_DIR}/active_ifaces"
        fi
        ;;
    down)
        printf '[#] ip link delete dev %s\n' "${iface}"
        grep -vxF "${iface}" "${MOCK_STATE_DIR}/active_ifaces" > "${MOCK_STATE_DIR}/active_ifaces.tmp" 2>/dev/null || true
        mv "${MOCK_STATE_DIR}/active_ifaces.tmp" "${MOCK_STATE_DIR}/active_ifaces"
        ;;
    *)
        exit 1
        ;;
esac
EOF

    cat > "${mdir}/ip" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-o" && "${2:-}" == "addr" ]]; then
    printf '4: %s    inet 10.10.0.2/32 scope global %s\n' "${5:-wg0}" "${5:-wg0}"
fi
EOF

    cat > "${mdir}/journalctl" <<'EOF'
#!/usr/bin/env bash
if [[ -s "${MOCK_STATE_DIR}/journal_lines" ]]; then
    cat "${MOCK_STATE_DIR}/journal_lines"
fi
EOF

    cat > "${mdir}/dmesg" <<'EOF'
#!/usr/bin/env bash
if [[ -s "${MOCK_STATE_DIR}/dmesg_lines" ]]; then
    cat "${MOCK_STATE_DIR}/dmesg_lines"
fi
EOF

    cat > "${mdir}/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${MOCK_STATE_DIR}/sudo_calls"
if [[ "${1:-}" == "--" ]]; then
    shift
fi
"$@"
EOF

    chmod 755 "${mdir}"/*
}
