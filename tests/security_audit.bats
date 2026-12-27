#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
    load_all_libs
}

teardown() {
    teardown_test_env
}

@test "SEGURIDAD: rechaza path traversal e inyeccion de comandos en subcomandos CLI" {
    local malicious
    for malicious in "../etc/passwd" "casa;id" '$(whoami)' "foo/bar" ".."; do
        run "${PROJECT_ROOT}/bin/wgadmin" up "${malicious}"
        [ "$status" -ne 0 ]

        run "${PROJECT_ROOT}/bin/wgadmin" down "${malicious}"
        [ "$status" -ne 0 ]

        run "${PROJECT_ROOT}/bin/wgadmin" status "${malicious}"
        [ "$status" -ne 0 ]

        run "${PROJECT_ROOT}/bin/wgadmin" delete "${malicious}" --yes
        [ "$status" -ne 0 ]
    done
}

@test "SEGURIDAD: bloquea Zip-Slip y archivos no .conf al importar tar.gz malicioso" {
    # 1. Tar con path traversal ../evil.conf
    local evil_tar="${TEST_TMP}/evil_traversal.tar.gz"
    python3 - "${evil_tar}" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w:gz") as tf:
    data = b"[Interface]\nPrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\n"
    info = tarfile.TarInfo(name="../evil.conf")
    info.size = len(data)
    tf.addfile(info, io.BytesIO(data))
PY
    run transfer_cmd_import "${evil_tar}" "" "1"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Entrada insegura"* ]]

    # 2. Tar con ruta absoluta /tmp/abs.conf
    local abs_tar="${TEST_TMP}/evil_abs.tar.gz"
    python3 - "${abs_tar}" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w:gz") as tf:
    data = b"[Interface]\nPrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\n"
    info = tarfile.TarInfo(name="/tmp/abs.conf")
    info.size = len(data)
    tf.addfile(info, io.BytesIO(data))
PY
    run transfer_cmd_import "${abs_tar}" "" "1"
    [ "$status" -ne 0 ]

    # 3. Tar con archivo ejecutable .sh no permitido
    local sh_tar="${TEST_TMP}/evil_sh.tar.gz"
    python3 - "${sh_tar}" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w:gz") as tf:
    data = b"echo hacked\n"
    info = tarfile.TarInfo(name="payload.sh")
    info.size = len(data)
    tf.addfile(info, io.BytesIO(data))
PY
    run transfer_cmd_import "${sh_tar}" "" "1"
    [ "$status" -ne 0 ]
    [[ "$output" == *"no permitido"* ]]
}

@test "SEGURIDAD: cero fugas de PrivateKey o PresharedKey en status, list y logs" {
    create_sample_conf "seguro" "0.0.0.0/0" "vpn.example.test:51820" "${TEST_PRIV_KEY_A}" "${TEST_PUB_KEY_A}"
    wg_cmd_up "seguro" >/dev/null
    logs_record_tunnel "seguro" "ERROR" "Fallo con PrivateKey = ${TEST_PRIV_KEY_A} y PresharedKey = ${TEST_PSK_A}"

    # Verificar que ni siquiera en el archivo de log en disco se persista la clave
    [ -f "${WGADMIN_LOG_DIR}/seguro.log" ]
    ! grep -qF "${TEST_PRIV_KEY_A}" "${WGADMIN_LOG_DIR}/seguro.log"
    ! grep -qF "${TEST_PSK_A}" "${WGADMIN_LOG_DIR}/seguro.log"

    run wg_cmd_list
    [ "$status" -eq 0 ]
    [[ "$output" != *"${TEST_PRIV_KEY_A}"* ]]

    run wg_cmd_status "seguro"
    [ "$status" -eq 0 ]
    [[ "$output" != *"${TEST_PRIV_KEY_A}"* ]]
    [[ "$output" != *"${TEST_PSK_A}"* ]]
    [[ "$output" == *"[REDACTED]"* ]]
}

@test "SEGURIDAD: Dockerfile cumple hardening (sin :latest, usuario no-root, HEALTHCHECK)" {
    local df="${PROJECT_ROOT}/Dockerfile"
    [ -f "${df}" ]
    ! grep -Eq '^FROM[[:space:]]+[^[:space:]]+:latest\b' "${df}"
    grep -Eq '^USER[[:space:]]+10001:10001' "${df}"
    grep -q 'HEALTHCHECK' "${df}"
}

@test "SEGURIDAD: .gitignore excluye secretos, claves y archivos .conf" {
    local gi="${PROJECT_ROOT}/.gitignore"
    [ -f "${gi}" ]
    grep -q '^\.env$' "${gi}"
    grep -q '^\*\.pem$' "${gi}"
    grep -q '^\*\.key$' "${gi}"
    grep -q '^\*\.conf$' "${gi}"
}

@test "SEGURIDAD: cero secretos hardcodeados ni eval peligroso en bin/ y lib/" {
    ! grep -rnE 'AIza[0-9A-Za-z\-_]{30,}|gh[pousr]_[A-Za-z0-9]{20,}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----|\bsk-[A-Za-z0-9]{20,}\b' \
        "${PROJECT_ROOT}/bin" "${PROJECT_ROOT}/lib"
    ! grep -rnE '(^|[[:space:];|&])eval[[:space:]]' "${PROJECT_ROOT}/bin" "${PROJECT_ROOT}/lib"
}
