#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
    load_all_libs
}

teardown() {
    teardown_test_env
}

@test "transfer exporta e importa perfil individual .conf sin cifrar con permisos 600" {
    create_sample_conf "casa" "0.0.0.0/0" "casa.example.test:51820"
    local out_file="${TEST_TMP}/export_casa.conf"

    run transfer_cmd_export "single" "casa" "${out_file}" "0"
    [ "$status" -eq 0 ]
    [ -f "${out_file}" ]
    local perm
    perm="$(stat -c '%a' "${out_file}")"
    [ "${perm}" = "600" ]

    # Importar con un nuevo nombre
    run transfer_cmd_import "${out_file}" "casa_copia" "0"
    [ "$status" -eq 0 ]
    [ -f "${WGADMIN_WG_DIR}/casa_copia.conf" ]
    cmp -s "${WGADMIN_WG_DIR}/casa.conf" "${WGADMIN_WG_DIR}/casa_copia.conf"
}

@test "transfer exporta e importa perfil individual cifrado AES-256 y rechaza clave erronea" {
    create_sample_conf "secreto" "10.0.0.0/8" "sec.example.test:51820"
    local enc_file="${TEST_TMP}/secreto.conf.enc"

    WGADMIN_PASSPHRASE="ClaveSuperSegura2026!" run transfer_cmd_export "single" "secreto" "${enc_file}" "1"
    [ "$status" -eq 0 ]
    [ -f "${enc_file}" ]
    # El archivo cifrado NO debe contener la PrivateKey en claro
    ! grep -qF "${TEST_PRIV_KEY_A}" "${enc_file}"

    # Intentar importar con clave incorrecta debe fallar
    WGADMIN_PASSPHRASE="ClaveIncorrecta" run transfer_cmd_import "${enc_file}" "fallo" "0"
    [ "$status" -ne 0 ]
    [ ! -f "${WGADMIN_WG_DIR}/fallo.conf" ]

    # Importar con clave correcta debe restaurar exactamente el perfil
    WGADMIN_PASSPHRASE="ClaveSuperSegura2026!" run transfer_cmd_import "${enc_file}" "restaurado" "0"
    [ "$status" -eq 0 ]
    [ -f "${WGADMIN_WG_DIR}/restaurado.conf" ]
    cmp -s "${WGADMIN_WG_DIR}/secreto.conf" "${WGADMIN_WG_DIR}/restaurado.conf"
}

@test "transfer exporta e importa backup completo .tar.gz cifrado con multiples perfiles" {
    create_sample_conf "casa" "0.0.0.0/0" "casa.example.test:51820"
    create_sample_conf "trabajo" "10.10.0.0/16" "corp.example.test:51820"
    local bundle="${TEST_TMP}/all_profiles.tar.gz.enc"

    WGADMIN_PASSPHRASE="BackupPass#2026" run transfer_cmd_export "all" "" "${bundle}" "1"
    [ "$status" -eq 0 ]
    [ -f "${bundle}" ]

    # Limpiar directorio de perfiles para simular equipo destino vacio
    rm -f "${WGADMIN_WG_DIR}"/*.conf

    WGADMIN_PASSPHRASE="BackupPass#2026" run transfer_cmd_import "${bundle}" "" "0"
    [ "$status" -eq 0 ]
    [ -f "${WGADMIN_WG_DIR}/casa.conf" ]
    [ -f "${WGADMIN_WG_DIR}/trabajo.conf" ]
    grep -q "corp.example.test:51820" "${WGADMIN_WG_DIR}/trabajo.conf"
}

@test "transfer protege contra sobrescritura accidental y permite --force" {
    create_sample_conf "casa" "0.0.0.0/0" "original.example.test:51820"
    local incoming="${TEST_TMP}/casa_nuevo.conf"
    cat > "${incoming}" <<EOF
[Interface]
PrivateKey = ${TEST_PRIV_KEY_B}
Address = 10.20.0.2/32

[Peer]
PublicKey = ${TEST_PUB_KEY_B}
Endpoint = nuevo.example.test:51820
AllowedIPs = 0.0.0.0/0
EOF

    # Sin --force respondiendo 'n', mantiene el original
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "n\n" | transfer_cmd_import "'"${incoming}"'" "casa" "0"
    '
    [ "$status" -eq 0 ]
    grep -q "original.example.test:51820" "${WGADMIN_WG_DIR}/casa.conf"

    # Con force=1 sobrescribe
    run transfer_cmd_import "${incoming}" "casa" "1"
    [ "$status" -eq 0 ]
    grep -q "nuevo.example.test:51820" "${WGADMIN_WG_DIR}/casa.conf"
}

@test "transfer_get_passphrase valida vacia, mismatch y coincidencia interactiva" {
    unset WGADMIN_PASSPHRASE
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "\n" | transfer_get_passphrase 1
    '
    [ "$status" -ne 0 ]

    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "uno\ndos\n" | transfer_get_passphrase 1
    '
    [ "$status" -ne 0 ]
    [[ "$output" == *"no coinciden"* ]]

    local got_pass
    got_pass="$(bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "iguales123\niguales123\n" | transfer_get_passphrase 1
    ' 2>/dev/null)"
    [ "${got_pass}" = "iguales123" ]
}

@test "transfer soporta flujo interactivo con navegador de directorios y archivos" {
    create_sample_conf "uno"
    create_sample_conf "dos"

    # Exportacion interactiva de backup completo sin cifrar navegando al directorio de backups:
    # 2 (backup completo) -> n (sin cifrar) -> s (seleccionar directorio actual de backups) -> manual_all.tar.gz (nombre)
    local out_tar="${WGADMIN_BACKUP_DIR}/manual_all.tar.gz"
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "2\nn\ns\nmanual_all.tar.gz\n" | transfer_cmd_export
    '
    [ "$status" -eq 0 ]
    [ -f "${out_tar}" ]

    # Importar tar.gz sin cifrar navegando en el browser (1=.., 2=manual_all.tar.gz)
    rm -f "${WGADMIN_WG_DIR}"/*.conf
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "2\n" | transfer_cmd_import "" "" "1"
    '
    [ "$status" -eq 0 ]
    [ -f "${WGADMIN_WG_DIR}/uno.conf" ]
    [ -f "${WGADMIN_WG_DIR}/dos.conf" ]

    # Exportar cancelado con 0
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "0\n" | transfer_cmd_export
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"cancelada"* ]]

    # Importar archivo inexistente falla
    run transfer_cmd_import "${TEST_TMP}/no_existe.conf" "x" "1"
    [ "$status" -ne 0 ]
    [[ "$output" == *"no existe"* ]]
}
