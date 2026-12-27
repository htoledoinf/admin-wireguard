#!/usr/bin/env bats

load 'helpers/common'

setup() {
    setup_test_env
    export INST_TEST_DIR="${TEST_TMP}/installer_sandbox"
    mkdir -p "${INST_TEST_DIR}/bin" "${INST_TEST_DIR}/share" "${INST_TEST_DIR}/sudoers.d" "${INST_TEST_DIR}/mock_pkg"

    export INSTALL_HOME="${INST_TEST_DIR}"
    export INSTALL_BIN_DIR="${INST_TEST_DIR}/bin"
    export INSTALL_SHARE_BASE="${INST_TEST_DIR}/share/admin-wireguard"
    export INSTALL_BASHRC="${INST_TEST_DIR}/.bashrc"
    export INSTALL_SUDOERS_DIR="${INST_TEST_DIR}/sudoers.d"
    export INSTALL_OS_RELEASE="${INST_TEST_DIR}/os-release"
    export INSTALL_TARGET_USER="testuser"
    export INSTALL_NO_SUDO="1"
    export INSTALL_WG_BIN="${TEST_TMP}/mocks/wg"
    export INSTALL_WG_QUICK_BIN="${TEST_TMP}/mocks/wg-quick"
    export INSTALL_VISUDO_BIN="${INST_TEST_DIR}/mock_pkg/visudo"

    # Mock de visudo que aprueba por defecto (o falla si MOCK_VISUDO_FAIL=1)
    cat > "${INSTALL_VISUDO_BIN}" <<'EOF'
#!/usr/bin/env bash
if [[ "${MOCK_VISUDO_FAIL:-0}" == "1" ]]; then
    exit 1
fi
exit 0
EOF
    chmod 755 "${INSTALL_VISUDO_BIN}"
}

teardown() {
    teardown_test_env
}

@test "install.sh: --version, --help y rechazo de entorno o flag invalido" {
    run "${PROJECT_ROOT}/install.sh" --version
    [ "$status" -eq 0 ]
    [[ "$output" == *"admin-wireguard-installer"* ]]

    run "${PROJECT_ROOT}/install.sh" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"--env"* ]]
    [[ "$output" == *"--local"* ]]

    run "${PROJECT_ROOT}/install.sh" install --env staging --local "${PROJECT_ROOT}" --no-sudoers
    [ "$status" -ne 0 ]
    [[ "$output" == *"Entorno inválido"* ]]

    run "${PROJECT_ROOT}/install.sh" --flag-raro
    [ "$status" -ne 0 ]
}

@test "install.sh: valida URLs de repositorio Git y rechaza inyecciones" {
    # shellcheck source=install.sh
    source "${PROJECT_ROOT}/install.sh"

    run inst_validate_repo_url "https://github.com/htoledoinf/admin-wireguard.git"
    [ "$status" -eq 0 ]
    run inst_validate_repo_url "git@github.com:htoledoinf/admin-wireguard.git"
    [ "$status" -eq 0 ]
    run inst_validate_repo_url "ssh://git@github.com/htoledoinf/admin-wireguard.git"
    [ "$status" -eq 0 ]

    local bad
    for bad in "" "http://inseguro.com/repo.git" "https://github.com/a/b;id" 'https://github.com/a/$(id)' "file:///etc/passwd"; do
        run inst_validate_repo_url "${bad}"
        [ "$status" -ne 0 ]
    done
}

@test "install.sh: detecta familias de distros Linux e instala WireGuard oficial por distro" {
    # Crear mocks de gestores de paquetes
    local pkg_log="${INST_TEST_DIR}/pkg_calls.log"
    : > "${pkg_log}"
    local pm
    for pm in apt-get dnf pacman zypper apk; do
        cat > "${INST_TEST_DIR}/mock_pkg/${pm}" <<EOF
#!/usr/bin/env bash
printf '%s %s\n' "${pm}" "\$*" >> "${pkg_log}"
exit 0
EOF
        chmod 755 "${INST_TEST_DIR}/mock_pkg/${pm}"
    done
    export PATH="${INST_TEST_DIR}/mock_pkg:${PATH}"

    # shellcheck source=install.sh
    source "${PROJECT_ROOT}/install.sh"

    # Ubuntu / Debian
    printf 'ID=ubuntu\nID_LIKE=debian\n' > "${INSTALL_OS_RELEASE}"
    run inst_install_wireguard_official
    [ "$status" -eq 0 ]
    grep -q "apt-get install -y wireguard wireguard-tools" "${pkg_log}"

    # Fedora
    printf 'ID=fedora\n' > "${INSTALL_OS_RELEASE}"
    run inst_install_wireguard_official
    [ "$status" -eq 0 ]
    grep -q "dnf install -y wireguard-tools" "${pkg_log}"

    # Rocky / RHEL
    printf 'ID=rocky\nID_LIKE="rhel centos fedora"\n' > "${INSTALL_OS_RELEASE}"
    run inst_install_wireguard_official
    [ "$status" -eq 0 ]
    grep -q "dnf install -y epel-release" "${pkg_log}"

    # Arch
    printf 'ID=arch\n' > "${INSTALL_OS_RELEASE}"
    run inst_install_wireguard_official
    [ "$status" -eq 0 ]
    grep -q "pacman -Sy --noconfirm wireguard-tools" "${pkg_log}"

    # openSUSE
    printf 'ID="opensuse-tumbleweed"\n' > "${INSTALL_OS_RELEASE}"
    run inst_install_wireguard_official
    [ "$status" -eq 0 ]
    grep -q "zypper --non-interactive install wireguard-tools" "${pkg_log}"

    # Alpine
    printf 'ID=alpine\n' > "${INSTALL_OS_RELEASE}"
    run inst_install_wireguard_official
    [ "$status" -eq 0 ]
    grep -q "apk add --no-cache wireguard-tools" "${pkg_log}"

    # Desconocida falla con instrucciones oficiales
    printf 'ID=mycustomos\n' > "${INSTALL_OS_RELEASE}"
    run inst_install_wireguard_official
    [ "$status" -ne 0 ]
    [[ "$output" == *"wireguard.com/install"* ]]
}

@test "install.sh: instala dev, pre y pro aislados en paralelo, actualiza y desinstala sin colisiones" {
    # Instalar dev, pre y pro desde --local
    run "${PROJECT_ROOT}/install.sh" install --env dev --local "${PROJECT_ROOT}" --no-sudoers
    [ "$status" -eq 0 ]
    [ -x "${INSTALL_BIN_DIR}/wgadmin-dev" ]
    run "${INSTALL_BIN_DIR}/wgadmin-dev" --version
    [ "$status" -eq 0 ]
    [[ "$output" == *"(dev)"* ]]

    run "${PROJECT_ROOT}/install.sh" install --env pre --local "${PROJECT_ROOT}" --no-sudoers
    [ "$status" -eq 0 ]
    [ -x "${INSTALL_BIN_DIR}/wgadmin-pre" ]
    run "${INSTALL_BIN_DIR}/wgadmin-pre" --version
    [ "$status" -eq 0 ]
    [[ "$output" == *"(pre)"* ]]

    run "${PROJECT_ROOT}/install.sh" install --env pro --local "${PROJECT_ROOT}" --no-sudoers
    [ "$status" -eq 0 ]
    [ -x "${INSTALL_BIN_DIR}/wgadmin" ]
    run "${INSTALL_BIN_DIR}/wgadmin" --version
    [ "$status" -eq 0 ]
    [[ "$output" == *"(pro)"* ]]

    # Verificar idempotencia en .bashrc (solo 1 bloque PATH tras 3 instalaciones)
    local marker_count
    marker_count="$(grep -c '# >>> admin-wireguard PATH >>>' "${INSTALL_BASHRC}")"
    [ "${marker_count}" -eq 1 ]

    # Update de dev
    run "${PROJECT_ROOT}/install.sh" update --env dev --local "${PROJECT_ROOT}" --no-sudoers
    [ "$status" -eq 0 ]

    # Check muestra los 3 entornos instalados
    run "${PROJECT_ROOT}/install.sh" check
    [ "$status" -eq 0 ]
    [[ "$output" == *"Entorno 'dev': instalado"* ]]
    [[ "$output" == *"Entorno 'pre': instalado"* ]]
    [[ "$output" == *"Entorno 'pro': instalado"* ]]

    # Desinstalar dev no afecta a pre ni pro
    run "${PROJECT_ROOT}/install.sh" uninstall --env dev --no-sudoers
    [ "$status" -eq 0 ]
    [ ! -e "${INSTALL_BIN_DIR}/wgadmin-dev" ]
    [ -x "${INSTALL_BIN_DIR}/wgadmin-pre" ]
    [ -x "${INSTALL_BIN_DIR}/wgadmin" ]
}

@test "install.sh: descarga via git mock y fallback via curl tarball de GitHub" {
    # 1. Mock de git clone copiando el repo local
    local mock_git="${INST_TEST_DIR}/mock_pkg/git"
    cat > "${mock_git}" <<EOF
#!/usr/bin/env bash
dest="\${@: -1}"
mkdir -p "\${dest}"
cp -R "${PROJECT_ROOT}/bin" "\${dest}/bin"
cp -R "${PROJECT_ROOT}/lib" "\${dest}/lib"
exit 0
EOF
    chmod 755 "${mock_git}"

    INSTALL_GIT_BIN="${mock_git}" run "${PROJECT_ROOT}/install.sh" install --env dev \
        --repo "https://github.com/htoledoinf/admin-wireguard.git" --no-sudoers
    [ "$status" -eq 0 ]
    [ -x "${INSTALL_BIN_DIR}/wgadmin-dev" ]

    # 2. Fallback curl cuando git no existe
    local fake_tar="${INST_TEST_DIR}/repo_archive.tar.gz"
    mkdir -p "${INST_TEST_DIR}/tar_src/admin-wireguard-pre"
    cp -R "${PROJECT_ROOT}/bin" "${PROJECT_ROOT}/lib" "${INST_TEST_DIR}/tar_src/admin-wireguard-pre/"
    tar -czf "${fake_tar}" -C "${INST_TEST_DIR}/tar_src" "admin-wireguard-pre"

    local mock_curl="${INST_TEST_DIR}/mock_pkg/curl"
    cat > "${mock_curl}" <<EOF
#!/usr/bin/env bash
out=""
while [[ "\$#" -gt 0 ]]; do
    if [[ "\$1" == "-o" ]]; then out="\$2"; shift 2; else shift; fi
done
cp "${fake_tar}" "\${out}"
EOF
    chmod 755 "${mock_curl}"

    INSTALL_GIT_BIN="/nonexistent/git" INSTALL_CURL_BIN="${mock_curl}" \
        run "${PROJECT_ROOT}/install.sh" install --env pre \
        --repo "https://github.com/htoledoinf/admin-wireguard.git" --no-sudoers
    [ "$status" -eq 0 ]
    [ -x "${INSTALL_BIN_DIR}/wgadmin-pre" ]
}

@test "install.sh: configura sudoers acotado (440), rechaza si visudo falla y limpia al desinstalar" {
    # Si visudo -cf falla, NO debe instalar ningun archivo en sudoers.d
    MOCK_VISUDO_FAIL=1 run "${PROJECT_ROOT}/install.sh" install --env pro --local "${PROJECT_ROOT}" --with-sudoers
    [ "$status" -ne 0 ]
    [ ! -f "${INSTALL_SUDOERS_DIR}/admin-wireguard-testuser" ]

    # Con visudo valido, instala regla acotada con permisos 440 y sin NOPASSWD: ALL
    MOCK_VISUDO_FAIL=0 run "${PROJECT_ROOT}/install.sh" install --env pro --local "${PROJECT_ROOT}" --with-sudoers
    [ "$status" -eq 0 ]
    local sfile="${INSTALL_SUDOERS_DIR}/admin-wireguard-testuser"
    [ -f "${sfile}" ]
    local perm
    perm="$(stat -c '%a' "${sfile}")"
    [ "${perm}" = "440" ]
    grep -q "WGADMIN_CMDS" "${sfile}"
    ! grep -q "NOPASSWD: ALL" "${sfile}"

    # Al desinstalar el ultimo entorno con --yes, limpia tambien sudoers
    run "${PROJECT_ROOT}/install.sh" uninstall --env pro --yes
    [ "$status" -eq 0 ]
    [ ! -f "${sfile}" ]
}

@test "install.sh: ofrece instalar WireGuard automaticamente cuando wg no existe (--install-deps)" {
    local pkg_log="${INST_TEST_DIR}/auto_deps.log"
    : > "${pkg_log}"
    cat > "${INST_TEST_DIR}/mock_pkg/apt-get" <<EOF
#!/usr/bin/env bash
printf 'apt-get %s\n' "\$*" >> "${pkg_log}"
exit 0
EOF
    chmod 755 "${INST_TEST_DIR}/mock_pkg/apt-get"
    printf 'ID=debian\n' > "${INSTALL_OS_RELEASE}"

    PATH="${INST_TEST_DIR}/mock_pkg:${PATH}" \
        INSTALL_WG_BIN="/nonexistent/wg" \
        INSTALL_WG_QUICK_BIN="/nonexistent/wg-quick" \
        run "${PROJECT_ROOT}/install.sh" install --env dev --local "${PROJECT_ROOT}" --install-deps --no-sudoers
    [ "$status" -eq 0 ]
    grep -q "apt-get install -y wireguard wireguard-tools" "${pkg_log}"
}
