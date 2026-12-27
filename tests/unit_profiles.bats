#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
    load_all_libs
}

teardown() {
    teardown_test_env
}

@test "profiles_cmd_create genera llaves automaticamente, guarda conf 600 y muestra clave publica" {
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "%s\n" \
            "nuevo" \
            "1" \
            "10.8.0.2/32" \
            "1.1.1.1" \
            "'"${TEST_PUB_KEY_B}"'" \
            "" \
            "vpn.test.local:51820" \
            "0.0.0.0/0" \
            "25" \
            "n" | profiles_cmd_create
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"Perfil 'nuevo' creado"* ]]
    [[ "$output" == *"${TEST_PUB_KEY_A}"* ]]
    [ -f "${WGADMIN_WG_DIR}/nuevo.conf" ]

    local perm
    perm="$(stat -c '%a' "${WGADMIN_WG_DIR}/nuevo.conf")"
    [ "${perm}" = "600" ]
    grep -q "Address = 10.8.0.2/32" "${WGADMIN_WG_DIR}/nuevo.conf"
    grep -q "Endpoint = vpn.test.local:51820" "${WGADMIN_WG_DIR}/nuevo.conf"
}

@test "profiles_cmd_create permite pegar PrivateKey existente y rechaza duplicados" {
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "%s\n" \
            "pegado" \
            "2" \
            "'"${TEST_PRIV_KEY_B}"'" \
            "10.9.0.5/32" \
            "" \
            "'"${TEST_PUB_KEY_B}"'" \
            "'"${TEST_PSK_A}"'" \
            "vpn2.test.local:51820" \
            "10.9.0.0/24" \
            "0" \
            "n" | profiles_cmd_create
    '
    [ "$status" -eq 0 ]
    grep -q "PrivateKey = ${TEST_PRIV_KEY_B}" "${WGADMIN_WG_DIR}/pegado.conf"
    grep -q "PresharedKey = ${TEST_PSK_A}" "${WGADMIN_WG_DIR}/pegado.conf"

    # Intentar crear perfil ya existente debe fallar
    run profiles_cmd_create "pegado"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Ya existe un perfil"* ]]
}

@test "profiles_cmd_edit actualiza perfil con backup y ofrece reiniciar si esta activo" {
    create_sample_conf "casa" "0.0.0.0/0" "old.example.test:51820"
    wg_cmd_up "casa" >/dev/null

    local fake_editor="${TEST_TMP}/mocks/editor_ok"
    cat > "${fake_editor}" <<'EOF'
#!/usr/bin/env bash
sed -i 's/old\.example\.test:51820/new.example.test:51820/' "$1"
EOF
    chmod 755 "${fake_editor}"

    EDITOR="${fake_editor}" run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "s\n" | profiles_cmd_edit "casa"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"actualizado correctamente"* ]]
    grep -q "new.example.test:51820" "${WGADMIN_WG_DIR}/casa.conf"
    # Respaldo creado
    local bak_count
    bak_count="$(find "${WGADMIN_BACKUP_DIR}" -name 'casa_*.conf.bak' | wc -l)"
    [ "${bak_count}" -ge 1 ]
    # Sigue activo tras reinicio
    grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"
}

@test "profiles_cmd_edit rechaza sintaxis rota sin alterar el perfil original" {
    create_sample_conf "casa" "0.0.0.0/0" "intact.example.test:51820"

    local fake_editor="${TEST_TMP}/mocks/editor_bad"
    cat > "${fake_editor}" <<'EOF'
#!/usr/bin/env bash
printf 'BASURA SIN SECCION\n' > "$1"
EOF
    chmod 755 "${fake_editor}"

    EDITOR="${fake_editor}" run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "n\n" | profiles_cmd_edit "casa"
    '
    [ "$status" -ne 0 ]
    [[ "$output" == *"permanece intacto"* ]]
    grep -q "intact.example.test:51820" "${WGADMIN_WG_DIR}/casa.conf"
}

@test "profiles_cmd_delete desactiva tunel activo, respalda si se pide y elimina el conf" {
    create_sample_conf "borrar"
    wg_cmd_up "borrar" >/dev/null

    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "borrar\ns\n" | profiles_cmd_delete "borrar"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"eliminado de forma segura"* ]]
    [ ! -f "${WGADMIN_WG_DIR}/borrar.conf" ]
    ! grep -qxF "borrar" "${MOCK_STATE_DIR}/active_ifaces"
    local bak_count
    bak_count="$(find "${WGADMIN_BACKUP_DIR}" -name 'borrar_*.conf.bak' | wc -l)"
    [ "${bak_count}" -ge 1 ]
}

@test "profiles_cmd_delete cancela si el nombre de confirmacion no coincide" {
    create_sample_conf "protegido"

    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "equivocado\n" | profiles_cmd_delete "protegido"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"Eliminación cancelada"* ]]
    [ -f "${WGADMIN_WG_DIR}/protegido.conf" ]
}

@test "profiles_cmd_edit detecta archivo sin cambios y perfil inexistente" {
    create_sample_conf "quieto"
    local noop_editor="${TEST_TMP}/mocks/editor_noop"
    printf '#!/usr/bin/env bash\nexit 0\n' > "${noop_editor}"
    chmod 755 "${noop_editor}"

    EDITOR="${noop_editor}" run profiles_cmd_edit "quieto"
    [ "$status" -eq 0 ]
    [[ "$output" == *"No se detectaron cambios"* ]]

    run profiles_cmd_edit "noexiste"
    [ "$status" -ne 0 ]
    [[ "$output" == *"no existe"* ]]
}

@test "profiles_cmd_create valida errores de entrada (clave invalida, address y endpoint vacios)" {
    # Opcion de clave invalida
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "mal1\n9\n" | profiles_cmd_create
    '
    [ "$status" -ne 0 ]

    # Address vacio
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "mal2\n1\n\n" | profiles_cmd_create
    '
    [ "$status" -ne 0 ]
    [[ "$output" == *"Address es obligatorio"* ]]

    # PublicKey de peer invalida
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "mal3\n1\n10.0.0.2/32\n\nclave-invalida\n" | profiles_cmd_create
    '
    [ "$status" -ne 0 ]
    [[ "$output" == *"PublicKey del servidor inválida"* ]]

    # Endpoint vacio
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "mal4\n1\n10.0.0.2/32\n\n'"${TEST_PUB_KEY_B}"'\n\n\n" | profiles_cmd_create
    '
    [ "$status" -ne 0 ]
    [[ "$output" == *"Endpoint es obligatorio"* ]]
}
