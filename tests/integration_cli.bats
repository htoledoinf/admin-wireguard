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

@test "CLI: menu interactivo navega submenus (Perfiles/Toggle, Status, Administrar, Transfer) con opcion Volver" {
    create_sample_conf "casa"
    local noop_ed="${TEST_TMP}/mocks/ed_noop"
    printf '#!/usr/bin/env bash\nexit 0\n' > "${noop_ed}"
    chmod 755 "${noop_ed}"

    # Recorrido completo por los 4 submenus sin prompts, con confirmacion S/N para desactivar y eliminar:
    # 1 (Perfiles) -> 1 (Toggle) -> 1 (casa: activa directo) -> 2 (Status) -> 1 (casa) -> 1 (Toggle) -> 1 (casa) -> S (confirmar desactivar) -> 0 (Volver)
    # 2 (Status activo) -> 1 (Refrescar) -> 0 (Volver)
    # 4 (Export/Import) -> 1 (Export) -> 1 (single) -> n (plain) -> 1 (casa) -> s (directorio backups) -> menu_casa.conf
    #                   -> 2 (Import) -> r (ruta manual) -> backup_file -> n (no sobrescribir) -> 0 (Volver)
    # 3 (Administrar) -> 2 (Edit) -> 1 (casa) -> 3 (Delete) -> 1 (casa) -> S (confirmar eliminar) -> n (sin respaldo) -> 0 (Volver)
    # 99 (opcion invalida) -> x (Salir)
    local exp_path="${WGADMIN_BACKUP_DIR}/menu_casa.conf"
    EDITOR="${noop_ed}" run bash -c '
        printf "1\n1\n1\n2\n1\n1\n1\nS\n0\n2\n1\n0\n4\n1\n1\nn\n1\ns\nmenu_casa.conf\n2\nr\n'"${exp_path}"'\nn\n0\n3\n2\n1\n3\n1\nS\nn\n0\n99\nx\n" | "'"${PROJECT_ROOT}"'/bin/wgadmin"
    '
    [ "$status" -eq 0 ]
    [ -f "${exp_path}" ]
    [[ "$output" == *"Perfiles y Conexión"* ]]
    [[ "$output" == *"Estado en vivo"* ]]
    [[ "$output" == *"Volver al menú principal"* ]]
    [[ "$output" == *"activado correctamente"* ]]
    [[ "$output" == *"desactivado correctamente"* ]]
    [[ "$output" == *"eliminado de forma segura"* ]]
    [[ "$output" == *"Opción no reconocida"* ]]
    [[ "$output" == *"Hasta pronto"* ]]
}

@test "CLI: tecla x/X permite salir inmediatamente desde cualquier subventana" {
    create_sample_conf "casa"

    # Salir con x desde Perfiles y Conexion
    run bash -c 'printf "1\nx\n" | "'"${PROJECT_ROOT}"'/bin/wgadmin"'
    [ "$status" -eq 0 ]
    [[ "$output" == *"Hasta pronto"* ]]

    # Salir con X desde Administrar perfiles
    run bash -c 'printf "3\nX\n" | "'"${PROJECT_ROOT}"'/bin/wgadmin"'
    [ "$status" -eq 0 ]
    [[ "$output" == *"Hasta pronto"* ]]

    # Salir con x desde el navegador de Exportar
    run bash -c 'printf "4\n1\n1\nn\n1\nx\n" | "'"${PROJECT_ROOT}"'/bin/wgadmin"'
    [ "$status" -eq 0 ]
    [[ "$output" == *"Hasta pronto"* ]]
}

@test "CLI: subcomando toggle activa y desactiva directamente desde terminal" {
    create_sample_conf "casa"
    run "${PROJECT_ROOT}/bin/wgadmin" toggle casa
    [ "$status" -eq 0 ]
    [[ "$output" == *"activado correctamente"* ]]

    run "${PROJECT_ROOT}/bin/wgadmin" toggle casa
    [ "$status" -eq 0 ]
    [[ "$output" == *"desactivado correctamente"* ]]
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
