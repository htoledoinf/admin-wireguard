#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
    load_all_libs
}

teardown() {
    teardown_test_env
}

@test "logs_record_tunnel crea archivo con permisos 600 y redacta secretos" {
    run logs_record_tunnel "casa" "INFO" "Config PrivateKey = ${TEST_PRIV_KEY_A} PresharedKey = ${TEST_PSK_A}"
    [ "$status" -eq 0 ]

    local log_file="${WGADMIN_LOG_DIR}/casa.log"
    [ -f "${log_file}" ]
    local perm
    perm="$(stat -c '%a' "${log_file}")"
    [ "${perm}" = "600" ]

    ! grep -qF "${TEST_PRIV_KEY_A}" "${log_file}"
    ! grep -qF "${TEST_PSK_A}" "${log_file}"
    grep -qF "[REDACTED]" "${log_file}"
}

@test "logs_get_active_tunnel_logs aisla exclusivamente el tunel activo y limita a 10 lineas" {
    local i
    for i in $(seq 1 15); do
        logs_record_tunnel "casa" "INFO" "evento_casa_${i}"
        logs_record_tunnel "trabajo" "INFO" "evento_trabajo_${i}"
    done

    run logs_get_active_tunnel_logs "casa" 10
    [ "$status" -eq 0 ]

    local line_count
    line_count="$(printf '%s\n' "${output}" | wc -l)"
    [ "${line_count}" -eq 10 ]
    [[ "$output" == *"evento_casa_15"* ]]
    [[ "$output" == *"evento_casa_6"* ]]
    [[ "$output" != *"evento_casa_5"* ]]
    [[ "$output" != *"evento_trabajo"* ]]
}

@test "logs_get_active_tunnel_logs incorpora journalctl y dmesg filtrados por interfaz" {
    printf 'Dec 27 08:00:00 host wg-quick[123]: RTNETLINK conflict on casa\n' > "${MOCK_STATE_DIR}/journal_lines"
    printf '[123.45] wireguard: casa: handshake did not complete\n[123.46] wireguard: otro: ignorar\n' > "${MOCK_STATE_DIR}/dmesg_lines"

    run logs_get_active_tunnel_logs "casa" 10
    [ "$status" -eq 0 ]
    [[ "$output" == *"RTNETLINK conflict on casa"* ]]
    [[ "$output" == *"wireguard: casa: handshake"* ]]
    [[ "$output" != *"otro: ignorar"* ]]
}

@test "logs_print_formatted maneja tunel sin logs y formatea errores y advertencias" {
    run logs_print_formatted "vacio" 10
    [ "$status" -eq 0 ]
    [[ "$output" == *"Sin eventos recientes"* ]]

    logs_record_tunnel "casa" "ERROR" "RTNETLINK answers: File exists"
    logs_record_tunnel "casa" "WARN" "Desactivando túnel previo"
    run logs_print_formatted "casa" 10
    [ "$status" -eq 0 ]
    [[ "$output" == *"RTNETLINK answers: File exists"* ]]
    [[ "$output" == *"Desactivando túnel previo"* ]]
}
