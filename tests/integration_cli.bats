#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
}

teardown() {
    teardown_test_env
}

@test "CLI: --version, --help y comando desconocido" {
    run "${PROJECT_ROOT}/bin/wgadmin" --version
    [ "$status" -eq 0 ]
    [[ "$output" == *"admin-wireguard"* ]]

    run "${PROJECT_ROOT}/bin/wgadmin" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"wgadmin up"* ]]
    [[ "$output" == *"wgadmin status"* ]]

    run "${PROJECT_ROOT}/bin/wgadmin" comando_inexistente
    [ "$status" -ne 0 ]
    [[ "$output" == *"Comando desconocido"* ]]
}

@test "CLI: flujo completo list -> up -> status -> logs -> export -> down -> delete -> import" {
    create_sample_conf "casa" "0.0.0.0/0" "vpn.example.test:51820"

    run "${PROJECT_ROOT}/bin/wgadmin" list
    [ "$status" -eq 0 ]
    [[ "$output" == *"casa"* ]]

    run "${PROJECT_ROOT}/bin/wgadmin" up casa
    [ "$status" -eq 0 ]
    [[ "$output" == *"activado correctamente"* ]]

    run "${PROJECT_ROOT}/bin/wgadmin" status
    [ "$status" -eq 0 ]
    [[ "$output" == *"Túnel: casa"* ]]
    [[ "$output" == *"1.00 MiB"* ]]

    run "${PROJECT_ROOT}/bin/wgadmin" logs casa 5
    [ "$status" -eq 0 ]
    [[ "$output" == *"Logs del túnel 'casa'"* ]]

    local exp_file="${TEST_TMP}/cli_casa.conf.enc"
    WGADMIN_PASSPHRASE="CliTestPass2026!" run "${PROJECT_ROOT}/bin/wgadmin" export --profile casa --output "${exp_file}" --encrypt
    [ "$status" -eq 0 ]
    [ -f "${exp_file}" ]

    run "${PROJECT_ROOT}/bin/wgadmin" down casa
    [ "$status" -eq 0 ]
    [[ "$output" == *"desactivado correctamente"* ]]

    run "${PROJECT_ROOT}/bin/wgadmin" delete casa --yes
    [ "$status" -eq 0 ]
    [ ! -f "${WGADMIN_WG_DIR}/casa.conf" ]

    WGADMIN_PASSPHRASE="CliTestPass2026!" run "${PROJECT_ROOT}/bin/wgadmin" import "${exp_file}" --name casa_restored --force
    [ "$status" -eq 0 ]
    [ -f "${WGADMIN_WG_DIR}/casa_restored.conf" ]
}

@test "CLI: menu interactivo responde a opciones 1 (listar), 4 (status) y 0 (salir)" {
    create_sample_conf "casa"
    run bash -c 'printf "1\n4\n99\n0\n" | "'"${PROJECT_ROOT}"'/bin/wgadmin"'
    [ "$status" -eq 0 ]
    [[ "$output" == *"admin-wireguard"* ]]
    [[ "$output" == *"Perfiles WireGuard disponibles"* ]]
    [[ "$output" == *"Estado, Tráfico y Logs de WireGuard"* ]]
    [[ "$output" == *"Opción no reconocida"* ]]
    [[ "$output" == *"Hasta pronto"* ]]
}

@test "CLI: subcomandos adicionales (up --switch/--keep-others, logs sin args, export --all --plain, edit, create)" {
    create_sample_conf "casa" "0.0.0.0/0"
    create_sample_conf "trabajo" "10.0.0.0/8"

    # logs sin tunel activo falla limpiamente
    run "${PROJECT_ROOT}/bin/wgadmin" logs
    [ "$status" -ne 0 ]

    run "${PROJECT_ROOT}/bin/wgadmin" up casa
    [ "$status" -eq 0 ]

    # logs sin especificar perfil toma el tunel activo
    run "${PROJECT_ROOT}/bin/wgadmin" logs
    [ "$status" -eq 0 ]
    [[ "$output" == *"Logs del túnel 'casa'"* ]]

    # up con --keep-others y luego --switch
    run "${PROJECT_ROOT}/bin/wgadmin" up trabajo --keep-others
    [ "$status" -eq 0 ]

    run "${PROJECT_ROOT}/bin/wgadmin" down casa
    [ "$status" -eq 0 ]

    run "${PROJECT_ROOT}/bin/wgadmin" up casa --switch
    [ "$status" -eq 0 ]

    # export --all --plain
    local out_all="${TEST_TMP}/all_plain.tar.gz"
    run "${PROJECT_ROOT}/bin/wgadmin" export --all --plain --output "${out_all}"
    [ "$status" -eq 0 ]
    [ -f "${out_all}" ]

    # edit con editor mock sin cambios
    local noop_ed="${TEST_TMP}/mocks/ed_noop"
    printf '#!/usr/bin/env bash\nexit 0\n' > "${noop_ed}"
    chmod 755 "${noop_ed}"
    EDITOR="${noop_ed}" run "${PROJECT_ROOT}/bin/wgadmin" edit casa
    [ "$status" -eq 0 ]

    # Flags invalidos en up, export e import
    run "${PROJECT_ROOT}/bin/wgadmin" up casa --badflag
    [ "$status" -ne 0 ]
    run "${PROJECT_ROOT}/bin/wgadmin" export --badflag
    [ "$status" -ne 0 ]
    run "${PROJECT_ROOT}/bin/wgadmin" import "${out_all}" --badflag
    [ "$status" -ne 0 ]
}

@test "CLI: menu interactivo permite activar (2), desactivar (3), crear (5), editar (6), eliminar (7), exportar (8) e importar (9)" {
    create_sample_conf "casa"
    local noop_ed="${TEST_TMP}/mocks/ed_noop"
    printf '#!/usr/bin/env bash\nexit 0\n' > "${noop_ed}"
    chmod 755 "${noop_ed}"
    local exp_path="${TEST_TMP}/menu_casa.conf"

    EDITOR="${noop_ed}" run bash -c '
        printf "2\n1\n3\n1\n6\n1\n8\n1\nn\n1\n'"${exp_path}"'\n9\n'"${exp_path}"'\n7\n1\ncasa\nn\n0\n" | "'"${PROJECT_ROOT}"'/bin/wgadmin"
    '
    [ "$status" -eq 0 ]
    [ -f "${exp_path}" ]
    [[ "$output" == *"activado correctamente"* ]]
    [[ "$output" == *"desactivado correctamente"* ]]
    [[ "$output" == *"eliminado de forma segura"* ]]
}
