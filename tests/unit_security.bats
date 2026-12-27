#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
    load_all_libs
}

teardown() {
    teardown_test_env
}

@test "sec_validate_profile_name acepta nombres validos de hasta 15 caracteres" {
    run sec_validate_profile_name "casa"
    [ "$status" -eq 0 ]

    run sec_validate_profile_name "wg0-prod_1.eu"
    [ "$status" -eq 0 ]

    run sec_validate_profile_name "a12345678901234"
    [ "$status" -eq 0 ]
}

@test "sec_validate_profile_name rechaza traversal, espacios, vacio, >15 chars e inyeccion" {
    local bad
    for bad in "" "../etc" "a/b" "a\\b" ".." "a..b" "mi vpn" "casa;id" '$(id)' '`id`' "1234567890123456" "-leading"; do
        run sec_validate_profile_name "${bad}"
        [ "$status" -ne 0 ]
    done
}

@test "sec_profile_path construye ruta segura y rechaza nombres maliciosos" {
    run sec_profile_path "oficina"
    [ "$status" -eq 0 ]
    [ "$output" = "${WGADMIN_WG_DIR}/oficina.conf" ]

    run sec_profile_path "../shadow"
    [ "$status" -ne 0 ]
}

@test "sec_validate_wg_conf_syntax valida archivos correctos y rechaza configuraciones rotas" {
    create_sample_conf "valido"
    run sec_validate_wg_conf_syntax "${WGADMIN_WG_DIR}/valido.conf"
    [ "$status" -eq 0 ]

    # Archivo vacio
    local empty_f="${TEST_TMP}/empty.conf"
    : > "${empty_f}"
    run sec_validate_wg_conf_syntax "${empty_f}"
    [ "$status" -ne 0 ]

    # Falta PrivateKey
    local no_pk="${TEST_TMP}/no_pk.conf"
    printf '[Interface]\nAddress = 10.0.0.2/32\n' > "${no_pk}"
    run sec_validate_wg_conf_syntax "${no_pk}"
    [ "$status" -ne 0 ]

    # PrivateKey con formato invalido
    local bad_pk="${TEST_TMP}/bad_pk.conf"
    printf '[Interface]\nPrivateKey = clave-corta\n' > "${bad_pk}"
    run sec_validate_wg_conf_syntax "${bad_pk}"
    [ "$status" -ne 0 ]

    # Seccion desconocida
    local bad_sec="${TEST_TMP}/bad_sec.conf"
    printf '[Interface]\nPrivateKey = %s\n[Hack]\nFoo = bar\n' "${TEST_PRIV_KEY_A}" > "${bad_sec}"
    run sec_validate_wg_conf_syntax "${bad_sec}"
    [ "$status" -ne 0 ]

    # Directiva fuera de seccion
    local stray="${TEST_TMP}/stray.conf"
    printf 'PrivateKey = %s\n[Interface]\n' "${TEST_PRIV_KEY_A}" > "${stray}"
    run sec_validate_wg_conf_syntax "${stray}"
    [ "$status" -ne 0 ]

    # Peer sin PublicKey
    local bad_peer="${TEST_TMP}/bad_peer.conf"
    printf '[Interface]\nPrivateKey = %s\n[Peer]\nEndpoint = 1.2.3.4:51820\n' "${TEST_PRIV_KEY_A}" > "${bad_peer}"
    run sec_validate_wg_conf_syntax "${bad_peer}"
    [ "$status" -ne 0 ]

    # PresharedKey invalida
    local bad_psk="${TEST_TMP}/bad_psk.conf"
    printf '[Interface]\nPrivateKey = %s\n[Peer]\nPublicKey = %s\nPresharedKey = mala\n' "${TEST_PRIV_KEY_A}" "${TEST_PUB_KEY_A}" > "${bad_psk}"
    run sec_validate_wg_conf_syntax "${bad_psk}"
    [ "$status" -ne 0 ]
}

@test "sec_redact_secrets oculta PrivateKey, PresharedKey y cabeceras PEM" {
    run sec_redact_secrets "PrivateKey = ${TEST_PRIV_KEY_A} PresharedKey = ${TEST_PSK_A}"
    [ "$status" -eq 0 ]
    [[ "$output" != *"${TEST_PRIV_KEY_A}"* ]]
    [[ "$output" != *"${TEST_PSK_A}"* ]]
    [[ "$output" == *"[REDACTED]"* ]]

    local pem_out
    pem_out="$(printf '%s\n' '-----BEGIN PRIVATE KEY-----' | sec_redact_secrets)"
    [[ "${pem_out}" == *"[REDACTED_PRIVATE_KEY]"* ]]
}

@test "sec_mktemp_file y sec_cleanup_temps crean archivos 600 y los eliminan al limpiar" {
    local f d
    f="$(sec_mktemp_file "testsec")"
    d="$(sec_mktemp_dir "testdir")"
    [ -f "${f}" ]
    [ -d "${d}" ]

    local f_perm d_perm
    f_perm="$(stat -c '%a' "${f}")"
    d_perm="$(stat -c '%a' "${d}")"
    [ "${f_perm}" = "600" ]
    [ "${d_perm}" = "700" ]

    sec_cleanup_temps
    [ ! -e "${f}" ]
    [ ! -e "${d}" ]
}

@test "sec_run_privileged invoca sudo con delimitador -- cuando WGADMIN_NO_SUDO=0" {
    WGADMIN_NO_SUDO=0
    run sec_run_privileged printf 'ok'
    [ "$status" -eq 0 ]
    [ "$output" = "ok" ]
    grep -q '^-- printf ok$' "${MOCK_STATE_DIR}/sudo_calls"
}

@test "ui helpers formatean bytes, handshake y badge de entorno correctamente" {
    run ui_format_bytes 512
    [ "$output" = "512 B" ]
    run ui_format_bytes 2048
    [ "$output" = "2.00 KiB" ]
    run ui_format_bytes 1048576
    [ "$output" = "1.00 MiB" ]
    run ui_format_bytes 1073741824
    [ "$output" = "1.00 GiB" ]
    run ui_format_bytes "no-num"
    [ "$output" = "0 B" ]

    run ui_format_handshake 0
    [ "$output" = "sin handshake aún" ]

    local now_ts
    now_ts="$(date +%s)"
    run ui_format_handshake $(( now_ts - 30 ))
    [[ "$output" == hace*s ]]
    run ui_format_handshake $(( now_ts - 125 ))
    [[ "$output" == hace*m* ]]
    run ui_format_handshake $(( now_ts - 7300 ))
    [[ "$output" == hace*h* ]]

    WGADMIN_ENV="pro"
    run config_env_badge
    [ "$output" = "PRO" ]
    WGADMIN_ENV="pre"
    run config_env_badge
    [ "$output" = "PRE" ]
    WGADMIN_ENV="dev"
    run config_env_badge
    [ "$output" = "DEV" ]
}

@test "ui soporta colores ANSI activos, banner por entorno, prompts y confirmaciones" {
    NO_COLOR="" WGADMIN_NO_COLOR=0 ui_init_colors
    [ -n "${C_CYAN}" ]
    [ -n "${C_GREEN}" ]

    WGADMIN_ENV="pro"
    run ui_banner "casa"
    [ "$status" -eq 0 ]
    [[ "$output" == *"[PRO]"* ]]

    WGADMIN_ENV="pre"
    run ui_banner "ninguno"
    [ "$status" -eq 0 ]
    [[ "$output" == *"[PRE]"* ]]

    local now_ts
    now_ts="$(date +%s)"
    run ui_format_handshake $(( now_ts - 90000 ))
    [[ "$output" == hace*d* ]]

    # ui_prompt con valor por defecto cuando se envia Enter vacio
    local val
    val="$(printf '\n' | ui_prompt "Etiqueta" "defecto")"
    [ "${val}" = "defecto" ]

    # ui_confirm con default 'y' y respuesta vacia
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "\n" | ui_confirm "Confirmar?" "y"
    '
    [ "$status" -eq 0 ]

    # ui_confirm con respuesta negativa explicita
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "n\n" | ui_confirm "Confirmar?" "y"
    '
    [ "$status" -ne 0 ]
}

@test "sec_validate_path rechaza vacio y saltos de linea" {
    run sec_validate_path "/tmp/archivo.conf"
    [ "$status" -eq 0 ]

    run sec_validate_path ""
    [ "$status" -ne 0 ]

    run sec_validate_path $'linea1\nlinea2'
    [ "$status" -ne 0 ]
}
