#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
    load_all_libs
    mkdir -p "${TEST_TMP}/fs/alfa/sub1" "${TEST_TMP}/fs/beta" "${TEST_TMP}/fs/.oculto"
    printf '[Interface]\nPrivateKey = %s\n' "${TEST_PRIV_KEY_A}" > "${TEST_TMP}/fs/alfa/casa.conf"
    printf 'dummy' > "${TEST_TMP}/fs/alfa/notas.txt"
    printf 'Salted__fake' > "${TEST_TMP}/fs/alfa/backup.tar.gz.enc"
    printf '[Interface]\nPrivateKey = %s\n' "${TEST_PRIV_KEY_A}" > "${TEST_TMP}/fs/.oculto/escondido.conf"
}

teardown() {
    teardown_test_env
}

@test "browser_is_wg_artifact clasifica correctamente formatos importables" {
    run browser_is_wg_artifact "casa.conf"
    [ "$status" -eq 0 ]
    run browser_is_wg_artifact "casa.conf.enc"
    [ "$status" -eq 0 ]
    run browser_is_wg_artifact "backup.tar.gz"
    [ "$status" -eq 0 ]
    run browser_is_wg_artifact "backup.tar.gz.enc"
    [ "$status" -eq 0 ]
    run browser_is_wg_artifact "documento.pdf"
    [ "$status" -ne 0 ]
}

@test "browser_list_subdirs y browser_list_files respetan filtro ocultos y solo WG" {
    run browser_list_subdirs "${TEST_TMP}/fs" 0
    [ "$status" -eq 0 ]
    [[ "$output" == *"alfa"* ]]
    [[ "$output" == *"beta"* ]]
    [[ "$output" != *".oculto"* ]]

    run browser_list_subdirs "${TEST_TMP}/fs" 1
    [ "$status" -eq 0 ]
    [[ "$output" == *".oculto"* ]]

    run browser_list_files "${TEST_TMP}/fs/alfa" 0 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"casa.conf"* ]]
    [[ "$output" == *"backup.tar.gz.enc"* ]]
    [[ "$output" != *"notas.txt"* ]]

    run browser_list_files "${TEST_TMP}/fs/alfa" 0 0
    [ "$status" -eq 0 ]
    [[ "$output" == *"notas.txt"* ]]
}

@test "browser_select_directory navega subdirectorios, sube con .., crea carpeta nueva y selecciona" {
    # Secuencia desde fs/:
    # 2 (entrar a alfa/) -> 2 (entrar a sub1/) -> 1 (subir a alfa/) -> n (nueva carpeta) -> mis_backups -> s (seleccionar)
    local chosen
    chosen="$(bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "2\n2\n1\nn\nmis_backups\ns\n" | browser_select_directory "'"${TEST_TMP}"'/fs"
    ' 2>/dev/null)"
    [ "${chosen}" = "${TEST_TMP}/fs/alfa/mis_backups" ]
    [ -d "${TEST_TMP}/fs/alfa/mis_backups" ]
}

@test "browser_select_directory soporta atajos h (Home), b (Backups), . (ocultos), r (manual) y 0 (cancelar)" {
    # Atajo h -> b -> . -> r (ruta nueva con confirmacion y) -> s
    local manual_dir="${TEST_TMP}/manual_export_dir"
    local chosen
    chosen="$(bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "h\nb\n.\n.\nr\n'"${manual_dir}"'\ny\ns\n" | browser_select_directory "'"${TEST_TMP}"'/fs"
    ' 2>/dev/null)"
    [ "${chosen}" = "${manual_dir}" ]
    [ -d "${manual_dir}" ]

    # Cancelar con 0 y salir global con x
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "0\n" | browser_select_directory "'"${TEST_TMP}"'/fs"
    '
    [ "$status" -eq 1 ]

    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "X\n" | browser_select_directory "'"${TEST_TMP}"'/fs"
    '
    [ "$status" -eq "${WGADMIN_EXIT_APP_CODE}" ]
}

@test "browser_select_file navega carpetas, cambia filtro [a], muestra ocultos [.] y selecciona archivo" {
    # Desde fs/: 2 (entrar a alfa/) -> 3 (backup.tar.gz.enc; 1=.., 2=sub1/, 3=backup.tar.gz.enc, 4=casa.conf)
    local chosen
    chosen="$(bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "2\n4\n" | browser_select_file "'"${TEST_TMP}"'/fs"
    ' 2>/dev/null)"
    [ "${chosen}" = "${TEST_TMP}/fs/alfa/casa.conf" ]

    # Usando [a] para ver todos los archivos y elegir notas.txt, y [r] ruta manual
    chosen="$(bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "h\nb\n.\nr\n'"${TEST_TMP}"'/fs/alfa/casa.conf\n" | browser_select_file "'"${TEST_TMP}"'/fs"
    ' 2>/dev/null)"
    [ "${chosen}" = "${TEST_TMP}/fs/alfa/casa.conf" ]

    # Cancelar con 0 y salir global con x
    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "a\n0\n" | browser_select_file "'"${TEST_TMP}"'/fs"
    '
    [ "$status" -eq 1 ]

    run bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf "x\n" | browser_select_file "'"${TEST_TMP}"'/fs"
    '
    [ "$status" -eq "${WGADMIN_EXIT_APP_CODE}" ]
}

@test "browser pagina automaticamente con > y < cuando hay mas de 8 carpetas o archivos sin pedir Enter" {
    mkdir -p "${TEST_TMP}/many_dirs"
    local i
    for i in $(seq -w 1 10); do
        mkdir -p "${TEST_TMP}/many_dirs/dir_${i}"
        printf '[Interface]\nPrivateKey = %s\n' "${TEST_PRIV_KEY_A}" > "${TEST_TMP}/many_dirs/file_${i}.conf"
    done

    # En directorios: pagina 1 tiene dir_01..dir_08 (2..9), > pasa a pagina 2 (dir_09=2, dir_10=3)
    local chosen_dir
    chosen_dir="$(bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf ">\n<\n>\n2\ns\n" | browser_select_directory "'"${TEST_TMP}"'/many_dirs"
    ' 2>/dev/null)"
    [ "${chosen_dir}" = "${TEST_TMP}/many_dirs/dir_09" ]

    # En archivos: 10 dirs + 10 files = 20 entradas -> pagina 3 (> >) tiene file_07..file_10 (2..5)
    local chosen_file
    chosen_file="$(bash -c '
        source "'"${WGADMIN_ROOT}"'/tests/helpers/common.bash"
        load_all_libs
        printf ">\n>\n<\n>\n2\n" | browser_select_file "'"${TEST_TMP}"'/many_dirs"
    ' 2>/dev/null)"
    [ "${chosen_file}" = "${TEST_TMP}/many_dirs/file_07.conf" ]
}
