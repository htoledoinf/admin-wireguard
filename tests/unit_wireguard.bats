#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
    load_all_libs
}

teardown() {
    teardown_test_env
}

@test "wg_cmd_list muestra mensaje limpio cuando no hay perfiles" {
    run wg_cmd_list
    [ "$status" -eq 0 ]
    [[ "$output" == *"No se encontraron perfiles"* ]]
}

@test "wg_cmd_list lista perfiles ordenados con estado, tipo de ruta y endpoint" {
    create_sample_conf "casa" "0.0.0.0/0, ::/0" "casa.example.test:51820"
    create_sample_conf "trabajo" "10.20.0.0/16" "corp.example.test:51820"
    printf 'casa\n' > "${MOCK_STATE_DIR}/active_ifaces"

    run wg_cmd_list
    [ "$status" -eq 0 ]
    [[ "$output" == *"casa"* ]]
    [[ "$output" == *"● ACTIVO"* ]]
    [[ "$output" == *"Full-tunnel"* ]]
    [[ "$output" == *"trabajo"* ]]
    [[ "$output" == *"○ inactivo"* ]]
    [[ "$output" == *"Split-tunnel"* ]]
    [[ "$output" == *"corp.example.test:51820"* ]]
}

@test "wg_profile_has_default_route diferencia full-tunnel de split-tunnel" {
    create_sample_conf "full" "0.0.0.0/0"
    create_sample_conf "split" "192.168.50.0/24"

    run wg_profile_has_default_route "full"
    [ "$status" -eq 0 ]

    run wg_profile_has_default_route "split"
    [ "$status" -ne 0 ]
}

@test "wg_cmd_up activa un perfil, registra log y evita reactivar si ya esta activo" {
    create_sample_conf "casa"

    run wg_cmd_up "casa"
    [ "$status" -eq 0 ]
    [[ "$output" == *"activado correctamente"* ]]
    grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"
    [ -f "${WGADMIN_LOG_DIR}/casa.log" ]

    # Segundo intento cuando ya esta activo
    run wg_cmd_up "casa"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ya se encuentra activo"* ]]
}

@test "wg_cmd_up detecta conflicto con otro tunel activo y soporta switch y keep" {
    create_sample_conf "casa" "0.0.0.0/0"
    create_sample_conf "trabajo" "0.0.0.0/0"

    wg_cmd_up "casa" >/dev/null

    # Modo --switch desactiva casa y activa trabajo
    run wg_cmd_up "trabajo" "switch"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Posible conflicto de ruta por defecto"* ]]
    ! grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"
    grep -qxF "trabajo" "${MOCK_STATE_DIR}/active_ifaces"

    # Modo --keep mantiene ambos activos
    run wg_cmd_up "casa" "keep"
    [ "$status" -eq 0 ]
    grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"
    grep -qxF "trabajo" "${MOCK_STATE_DIR}/active_ifaces"
}

@test "wg_cmd_up registra error de activacion cuando wg-quick falla" {
    create_sample_conf "roto"
    export MOCK_WG_QUICK_FAIL=1

    run wg_cmd_up "roto"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Error al activar"* ]]
    grep -q "RTNETLINK" "${WGADMIN_LOG_DIR}/roto.log"
}

@test "wg_cmd_down desactiva tunel activo e informa si ya estaba inactivo" {
    create_sample_conf "casa"
    wg_cmd_up "casa" >/dev/null

    run wg_cmd_down "casa"
    [ "$status" -eq 0 ]
    [[ "$output" == *"desactivado correctamente"* ]]
    ! grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"

    run wg_cmd_down "casa"
    [ "$status" -eq 0 ]
    [[ "$output" == *"no está activo"* ]]
}

@test "wg_cmd_status muestra estado, trafico, handshake y logs del tunel activo" {
    create_sample_conf "casa"
    wg_cmd_up "casa" >/dev/null

    run wg_cmd_status
    [ "$status" -eq 0 ]
    [[ "$output" == *"Túnel: casa"* ]]
    [[ "$output" == *"10.10.0.2/32"* ]]
    [[ "$output" == *"198.51.100.10:51820"* ]]
    [[ "$output" == *"1.00 MiB"* ]]
    [[ "$output" == *"512.00 KiB"* ]]
    [[ "$output" == *"Logs recientes del túnel activo 'casa'"* ]]
    [[ "$output" != *"${TEST_PRIV_KEY_A}"* ]]
}

@test "wg_cmd_status informa cuando no hay tuneles activos y soporta perfil inactivo" {
    run wg_cmd_status
    [ "$status" -eq 0 ]
    [[ "$output" == *"No hay túneles WireGuard activos"* ]]

    create_sample_conf "oficina"
    run wg_cmd_status "oficina"
    [ "$status" -eq 0 ]
    [[ "$output" == *"no está activo actualmente"* ]]
}

@test "wg_select_profile permite elegir perfiles, paginar (< / >), elegir todos (a), cancelar (0) y salir (x)" {
    create_sample_conf "alfa"
    create_sample_conf "beta"
    wg_cmd_up "alfa" >/dev/null

    # Seleccionar primer perfil inactivo (beta)
    local sel
    sel="$(printf '1\n' | wg_select_profile "Elige" "inactive" 2>/dev/null)"
    [ "${sel}" = "beta" ]

    # Seleccionar primer perfil activo (alfa)
    sel="$(printf '1\n' | wg_select_profile "Elige" "active" 2>/dev/null)"
    [ "${sel}" = "alfa" ]

    # Opcion 'a' cuando allow_all_opt=1 devuelve __ALL__
    sel="$(printf 'a\n' | wg_select_profile "Elige" "all" "1" 2>/dev/null)"
    [ "${sel}" = "__ALL__" ]

    # Cancelar con 0
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "0\n" | wg_select_profile "Elige" "all"
    '
    [ "$status" -eq 1 ]

    # Salir global con x
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "x\n" | wg_select_profile "Elige" "all"
    '
    [ "$status" -eq "${WGADMIN_EXIT_APP_CODE}" ]

    # Paginacion con mas de 9 perfiles (> avanza a pagina 2, < vuelve, > y 1 elige el 10mo)
    local n
    for n in $(seq -w 1 10); do
        create_sample_conf "vpn${n}"
    done
    sel="$(printf '>\n<\n>\n1\n' | wg_select_profile "Paginado" "all" 2>/dev/null)"
    [ -n "${sel}" ]
}

@test "wg_cmd_up interactivo ante conflicto pide confirmacion S/N para cambiar o mantener ambos" {
    create_sample_conf "casa" "0.0.0.0/0"
    create_sample_conf "trabajo" "0.0.0.0/0"
    wg_cmd_up "casa" >/dev/null

    # N (no cambiar) y N (no mantener ambos): cancelar
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "N\nn\n" | wg_cmd_up "trabajo" "ask"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"Activación cancelada"* ]]
    ! grep -qxF "trabajo" "${MOCK_STATE_DIR}/active_ifaces"

    # n (no cambiar) y S (mantener ambos): activa trabajo manteniendo casa
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "n\nS\n" | wg_cmd_up "trabajo" "ask"
    '
    [ "$status" -eq 0 ]
    grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"
    grep -qxF "trabajo" "${MOCK_STATE_DIR}/active_ifaces"

    # S (cambiar) desactiva activos previos y deja solo el nuevo
    wg_cmd_down "trabajo" "1" >/dev/null
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "S\n" | wg_cmd_up "trabajo" "ask"
    '
    [ "$status" -eq 0 ]
    ! grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"
    grep -qxF "trabajo" "${MOCK_STATE_DIR}/active_ifaces"

    # Error si el perfil no existe
    run wg_cmd_up "inexistente"
    [ "$status" -ne 0 ]
    [[ "$output" == *"no existe"* ]]
}

@test "wg_cmd_down solicita confirmacion S/N cuando skip_confirm=0 y registra error si wg-quick falla" {
    create_sample_conf "casa"
    wg_cmd_up "casa" >/dev/null

    # Confirmacion N cancela desactivacion
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "N\n" | wg_cmd_down "casa" "0"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"Desactivación cancelada"* ]]
    grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"

    # Confirmacion S desactiva
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "S\n" | wg_cmd_down "casa" "0"
    '
    [ "$status" -eq 0 ]
    ! grep -qxF "casa" "${MOCK_STATE_DIR}/active_ifaces"

    wg_cmd_up "casa" >/dev/null
    export MOCK_WG_QUICK_FAIL=1

    run wg_cmd_down "casa" "1"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Error al desactivar"* ]]
}

@test "wg_resolve_profile_selector y wg_cmd_toggle alternan por numero y nombre con confirmacion S/N al desactivar" {
    create_sample_conf "alfa"
    create_sample_conf "beta"

    run wg_resolve_profile_selector "2"
    [ "$status" -eq 0 ]
    [ "$output" = "beta" ]

    run wg_resolve_profile_selector "alfa"
    [ "$status" -eq 0 ]
    [ "$output" = "alfa" ]

    run wg_resolve_profile_selector "99"
    [ "$status" -ne 0 ]

    run wg_resolve_profile_selector "../hack"
    [ "$status" -ne 0 ]

    # Toggle #1 (alfa) activa directo sin confirmacion
    run wg_cmd_toggle "1"
    [ "$status" -eq 0 ]
    grep -qxF "alfa" "${MOCK_STATE_DIR}/active_ifaces"

    # Segundo toggle #1 (alfa) solicita confirmacion S/N -> responder s desactiva
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "s\n" | wg_cmd_toggle "1" "ask" "0"
    '
    [ "$status" -eq 0 ]
    ! grep -qxF "alfa" "${MOCK_STATE_DIR}/active_ifaces"

    # Toggle interactivo con x devuelve codigo de salida global
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "x\n" | wg_cmd_toggle
    '
    [ "$status" -eq "${WGADMIN_EXIT_APP_CODE}" ]
}
