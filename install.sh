#!/usr/bin/env bash
# install.sh — Instalador, actualizador y desinstalador automatizado de admin-wireguard (wgadmin).
# Soporta entornos aislados (dev / pre / pro), descarga desde GitHub (git + fallback curl),
# modo --local, verificación e instalación oficial de WireGuard, configuración idempotente de
# ~/.bashrc y regla opcional validada con visudo en /etc/sudoers.d/.

set -uo pipefail

readonly INSTALLER_VERSION="1.0.0"
readonly INSTALLER_APP="admin-wireguard"

# Valores configurables e inyectables para pruebas aisladas
INSTALL_ENV="${WGADMIN_INSTALL_ENV:-pro}"
INSTALL_ACTION="install"
INSTALL_REPO_URL="${WGADMIN_REPO_URL:-https://github.com/htoledoinf/admin-wireguard.git}"
INSTALL_LOCAL_PATH=""
INSTALL_DEPS_AUTO=0
INSTALL_SUDOERS_MODE="ask" # ask | yes | no
INSTALL_ASSUME_YES=0

INSTALL_HOME="${HOME}"
INSTALL_BIN_DIR="${INSTALL_BIN_DIR:-${INSTALL_HOME}/.local/bin}"
INSTALL_SHARE_BASE="${INSTALL_SHARE_BASE:-${INSTALL_HOME}/.local/share/${INSTALLER_APP}}"
INSTALL_BASHRC="${INSTALL_BASHRC:-${INSTALL_HOME}/.bashrc}"
INSTALL_OS_RELEASE="${INSTALL_OS_RELEASE:-/etc/os-release}"
INSTALL_SUDOERS_DIR="${INSTALL_SUDOERS_DIR:-/etc/sudoers.d}"
INSTALL_TARGET_USER="${INSTALL_TARGET_USER:-${USER:-$(id -un 2>/dev/null || printf 'user')}}"

INSTALL_SUDO_BIN="${INSTALL_SUDO_BIN:-sudo}"
INSTALL_GIT_BIN="${INSTALL_GIT_BIN:-git}"
INSTALL_CURL_BIN="${INSTALL_CURL_BIN:-curl}"
INSTALL_VISUDO_BIN="${INSTALL_VISUDO_BIN:-visudo}"
INSTALL_WG_BIN="${INSTALL_WG_BIN:-wg}"
INSTALL_WG_QUICK_BIN="${INSTALL_WG_QUICK_BIN:-wg-quick}"
INSTALL_NO_SUDO="${INSTALL_NO_SUDO:-0}"

# Colores ANSI (respetando NO_COLOR)
if [[ -n "${NO_COLOR:-}" ]] || [[ "${WGADMIN_NO_COLOR:-0}" == "1" ]]; then
    IC_RESET=""; IC_BOLD=""; IC_GREEN=""; IC_YELLOW=""; IC_RED=""; IC_CYAN=""
else
    IC_RESET=$'\033[0m'; IC_BOLD=$'\033[1m'; IC_GREEN=$'\033[32m'
    IC_YELLOW=$'\033[33m'; IC_RED=$'\033[31m'; IC_CYAN=$'\033[36m'
fi

INSTALL_TMP_DIRS=()

inst_cleanup() {
    local d
    for d in "${INSTALL_TMP_DIRS[@]}"; do
        if [[ -n "${d}" && -e "${d}" ]]; then
            rm -rf -- "${d}" 2>/dev/null || true
        fi
    done
    INSTALL_TMP_DIRS=()
}
trap inst_cleanup EXIT INT TERM

inst_ok()    { printf '%s✔%s %s\n' "${IC_GREEN}${IC_BOLD}" "${IC_RESET}" "$1"; }
inst_warn()  { printf '%s▲%s %s%s%s\n' "${IC_YELLOW}${IC_BOLD}" "${IC_RESET}" "${IC_YELLOW}" "$1" "${IC_RESET}"; }
inst_error() { printf '%s✖%s %s%s%s\n' "${IC_RED}${IC_BOLD}" "${IC_RESET}" "${IC_RED}" "$1" "${IC_RESET}" >&2; }
inst_info()  { printf '%sℹ%s %s\n' "${IC_CYAN}${IC_BOLD}" "${IC_RESET}" "$1"; }

inst_run_privileged() {
    if [[ "${INSTALL_NO_SUDO}" == "1" ]] || [[ "${EUID}" -eq 0 ]]; then
        "$@"
    else
        "${INSTALL_SUDO_BIN}" -- "$@"
    fi
}

inst_confirm() {
    local question="$1"
    local default_yes="${2:-n}"
    if [[ "${INSTALL_ASSUME_YES}" == "1" ]]; then
        return 0
    fi
    local answer=""
    printf '%s▲ %s (S=Si / N=No)%s ' "${IC_YELLOW}${IC_BOLD}" "${question}" "${IC_RESET}" >&2
    if [[ -t 0 ]]; then
        while true; do
            IFS= read -rsn1 answer || { printf '\n' >&2; return 1; }
            case "${answer}" in
                s|S) printf 'S\n' >&2; return 0 ;;
                n|N) printf 'N\n' >&2; return 1 ;;
                "")
                    if [[ "${default_yes}" == "s" || "${default_yes}" == "y" ]]; then
                        printf 'S\n' >&2; return 0
                    elif [[ "${default_yes}" == "n" ]]; then
                        printf 'N\n' >&2; return 1
                    fi
                    ;;
            esac
        done
    fi
    IFS= read -r answer || true
    answer="${answer,,}"
    if [[ -z "${answer}" ]]; then
        [[ "${default_yes}" == "s" || "${default_yes}" == "y" ]]
        return $?
    fi
    [[ "${answer}" == "s" || "${answer}" == "si" || "${answer}" == "sí" || "${answer}" == "y" || "${answer}" == "yes" ]]
}

# Valida el entorno destino (solo dev, pre o pro)
inst_validate_env() {
    case "${1:-}" in
        dev|pre|pro) return 0 ;;
        *)
            inst_error "Entorno inválido: '${1:-}'. Valores permitidos: dev, pre, pro."
            return 1
            ;;
    esac
}

# Devuelve el nombre del comando en ~/.local/bin para el entorno dado
inst_cmd_name_for_env() {
    case "$1" in
        pro) printf 'wgadmin' ;;
        pre) printf 'wgadmin-pre' ;;
        dev) printf 'wgadmin-dev' ;;
        *)   return 1 ;;
    esac
}

# Valida URL de repositorio Git segura (https://, ssh:// o git@host:path, sin espacios ni control chars)
inst_validate_repo_url() {
    local url="${1:-}"
    if [[ -z "${url}" ]]; then
        return 1
    fi
    if [[ "${url}" =~ [[:space:]\;\&\|\$\`] ]]; then
        return 1
    fi
    if [[ "${url}" =~ ^https://[A-Za-z0-9._-]+/[A-Za-z0-9._/-]+$ ]] || \
       [[ "${url}" =~ ^ssh://[A-Za-z0-9._@-]+(:[0-9]+)?/[A-Za-z0-9._/-]+$ ]] || \
       [[ "${url}" =~ ^git@[A-Za-z0-9._-]+:[A-Za-z0-9._/-]+$ ]]; then
        return 0
    fi
    return 1
}

# Detecta la familia de distribución Linux desde /etc/os-release
inst_detect_distro_family() {
    local os_file="${INSTALL_OS_RELEASE}"
    if [[ ! -f "${os_file}" ]]; then
        printf 'unknown'
        return 0
    fi
    local id="" id_like=""
    id="$(awk -F'=' '/^ID=/{gsub(/"/, "", $2); print tolower($2); exit}' "${os_file}")"
    id_like="$(awk -F'=' '/^ID_LIKE=/{gsub(/"/, "", $2); print tolower($2); exit}' "${os_file}")"

    case "${id}" in
        ubuntu|debian|linuxmint|pop|kali|raspbian) printf 'debian'; return 0 ;;
        fedora)                                    printf 'fedora'; return 0 ;;
        rhel|centos|rocky|almalinux)               printf 'rhel'; return 0 ;;
        arch|manjaro|endeavouros)                  printf 'arch'; return 0 ;;
        opensuse*|sles)                            printf 'suse'; return 0 ;;
        alpine)                                    printf 'alpine'; return 0 ;;
    esac

    case "${id_like}" in
        *debian*|*ubuntu*) printf 'debian' ;;
        *fedora*)          printf 'fedora' ;;
        *rhel*|*centos*)   printf 'rhel' ;;
        *arch*)            printf 'arch' ;;
        *suse*)            printf 'suse' ;;
        *)                 printf 'unknown' ;;
    esac
}

# Instala WireGuard desde los repositorios oficiales de la distribución Linux detectada
inst_install_wireguard_official() {
    local family
    family="$(inst_detect_distro_family)"
    inst_info "Distribución detectada: ${family}. Instalando WireGuard desde repositorio oficial..."

    case "${family}" in
        debian)
            inst_run_privileged apt-get update && \
            inst_run_privileged apt-get install -y wireguard wireguard-tools || return 1
            if ! command -v resolvectl >/dev/null 2>&1 && ! command -v resolvconf >/dev/null 2>&1; then
                inst_run_privileged apt-get install -y openresolv 2>/dev/null || \
                inst_run_privileged apt-get install -y resolvconf 2>/dev/null || true
            fi
            ;;
        fedora)
            inst_run_privileged dnf install -y wireguard-tools || return 1
            ;;
        rhel)
            inst_run_privileged dnf install -y epel-release || true
            inst_run_privileged dnf install -y wireguard-tools || return 1
            ;;
        arch)
            inst_run_privileged pacman -Sy --noconfirm wireguard-tools || return 1
            ;;
        suse)
            inst_run_privileged zypper --non-interactive install wireguard-tools || return 1
            ;;
        alpine)
            inst_run_privileged apk add --no-cache wireguard-tools || return 1
            ;;
        *)
            inst_error "Distribución no reconocida automáticamente ('${family}')."
            inst_info "Instala WireGuard manualmente siguiendo: https://www.wireguard.com/install/"
            return 1
            ;;
    esac
    inst_ok "WireGuard instalado correctamente desde el repositorio oficial (${family})."
    return 0
}

# Verifica dependencias de WireGuard y utilidades base; ofrece instalar WireGuard si falta
inst_check_dependencies() {
    local allow_install="${1:-1}"
    local missing_wg=0

    if command -v "${INSTALL_WG_BIN}" >/dev/null 2>&1 && command -v "${INSTALL_WG_QUICK_BIN}" >/dev/null 2>&1; then
        inst_ok "WireGuard detectado ($(command -v "${INSTALL_WG_BIN}") y $(command -v "${INSTALL_WG_QUICK_BIN}"))."
    else
        missing_wg=1
        inst_warn "WireGuard (wg / wg-quick) no está instalado en este equipo."
        if [[ "${allow_install}" == "1" ]]; then
            if [[ "${INSTALL_DEPS_AUTO}" == "1" ]] || inst_confirm "¿Deseas instalar WireGuard ahora desde el repositorio oficial de tu distribución?" "s"; then
                inst_install_wireguard_official || return 1
                missing_wg=0
            else
                inst_warn "Continuando sin instalar WireGuard; deberás instalarlo antes de levantar túneles."
            fi
        fi
    fi

    local tool
    for tool in ip openssl tar gzip; do
        if command -v "${tool}" >/dev/null 2>&1; then
            inst_ok "Dependencia '${tool}' disponible."
        else
            inst_warn "Dependencia recomendada no encontrada: '${tool}'."
        fi
    done

    return "${missing_wg}"
}

# Obtiene los archivos fuente del proyecto (--local, git clone o fallback curl tarball de GitHub)
inst_fetch_source() {
    local env="$1"
    local dest_dir="$2"

    if [[ -n "${INSTALL_LOCAL_PATH}" ]]; then
        if [[ ! -f "${INSTALL_LOCAL_PATH}/bin/wgadmin" ]] || [[ ! -d "${INSTALL_LOCAL_PATH}/lib" ]]; then
            inst_error "Directorio local inválido (faltan bin/wgadmin o lib/): ${INSTALL_LOCAL_PATH}"
            return 1
        fi
        cp -R "${INSTALL_LOCAL_PATH}/bin" "${dest_dir}/bin"
        cp -R "${INSTALL_LOCAL_PATH}/lib" "${dest_dir}/lib"
        inst_ok "Archivos cargados desde copia local: ${INSTALL_LOCAL_PATH}"
        return 0
    fi

    if ! inst_validate_repo_url "${INSTALL_REPO_URL}"; then
        inst_error "URL de repositorio inválida: '${INSTALL_REPO_URL}'."
        return 1
    fi

    if command -v "${INSTALL_GIT_BIN}" >/dev/null 2>&1; then
        inst_info "Descargando rama '${env}' vía git desde ${INSTALL_REPO_URL}..."
        if "${INSTALL_GIT_BIN}" clone --depth 1 --branch "${env}" -- "${INSTALL_REPO_URL}" "${dest_dir}" >/dev/null 2>&1; then
            if [[ -f "${dest_dir}/bin/wgadmin" && -d "${dest_dir}/lib" ]]; then
                inst_ok "Repositorio descargado correctamente (rama '${env}')."
                return 0
            fi
        fi
        inst_warn "Descarga vía git falló; verificando fallback con curl (solo repos públicos GitHub)..."
    fi

    # Fallback curl para URLs HTTPS de GitHub
    if command -v "${INSTALL_CURL_BIN}" >/dev/null 2>&1 && [[ "${INSTALL_REPO_URL}" =~ ^https://github\.com/([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)(\.git)?$ ]]; then
        local owner="${BASH_REMATCH[1]}"
        local repo="${BASH_REMATCH[2]}"
        repo="${repo%.git}"
        local tar_url="https://github.com/${owner}/${repo}/archive/refs/heads/${env}.tar.gz"
        local tmp_tar="${dest_dir}/source.tar.gz"
        mkdir -p -- "${dest_dir}"
        inst_info "Descargando tarball desde ${tar_url}..."
        if "${INSTALL_CURL_BIN}" -fsSL "${tar_url}" -o "${tmp_tar}" && \
           tar -xzf "${tmp_tar}" -C "${dest_dir}" --strip-components=1; then
            rm -f -- "${tmp_tar}"
            if [[ -f "${dest_dir}/bin/wgadmin" && -d "${dest_dir}/lib" ]]; then
                inst_ok "Código descargado vía curl correctamente (rama '${env}')."
                return 0
            fi
        fi
    fi

    inst_error "No se pudo descargar la rama '${env}' desde ${INSTALL_REPO_URL}."
    return 1
}

# Agrega ~/.local/bin al PATH en ~/.bashrc de forma estrictamente idempotente
inst_ensure_bashrc_path() {
    local rc_file="${INSTALL_BASHRC}"
    local marker_start="# >>> admin-wireguard PATH >>>"
    local marker_end="# <<< admin-wireguard PATH <<<"

    mkdir -p -- "$(dirname -- "${rc_file}")"
    if [[ ! -f "${rc_file}" ]]; then
        : > "${rc_file}"
    fi

    if grep -qF "${marker_start}" "${rc_file}" 2>/dev/null; then
        inst_ok "PATH en ${rc_file} ya configurado (sin duplicados)."
        return 0
    fi

    {
        printf '\n%s\n' "${marker_start}"
        # shellcheck disable=SC2016
        printf 'if [ -d "%s" ] && [[ ":$PATH:" != *":%s:"* ]]; then\n' "${INSTALL_BIN_DIR}" "${INSTALL_BIN_DIR}"
        # shellcheck disable=SC2016
        printf '    export PATH="%s:$PATH"\n' "${INSTALL_BIN_DIR}"
        printf 'fi\n'
        printf '%s\n' "${marker_end}"
    } >> "${rc_file}"

    inst_ok "Agregado ${INSTALL_BIN_DIR} al PATH en ${rc_file}."
    return 0
}

# Configura regla opcional y acotada en /etc/sudoers.d/ validada con visudo -cf
inst_configure_sudoers() {
    local user="${INSTALL_TARGET_USER}"
    if [[ ! "${user}" =~ ^[a-zA-Z0-9._-]+$ ]]; then
        inst_error "Nombre de usuario inválido para sudoers: '${user}'."
        return 1
    fi

    local wg_path wgq_path
    wg_path="$(command -v "${INSTALL_WG_BIN}" 2>/dev/null || printf '/usr/bin/wg')"
    wgq_path="$(command -v "${INSTALL_WG_QUICK_BIN}" 2>/dev/null || printf '/usr/bin/wg-quick')"

    local tmp_dir tmp_sudoers target_file
    tmp_dir="$(umask 077 && mktemp -d "${TMPDIR:-/tmp}/wgadmin_sudoers.XXXXXX")"
    INSTALL_TMP_DIRS+=("${tmp_dir}")
    tmp_sudoers="${tmp_dir}/rule"
    target_file="${INSTALL_SUDOERS_DIR}/admin-wireguard-${user}"

    cat > "${tmp_sudoers}" <<EOF
# Regla acotada generada por admin-wireguard para el usuario ${user}
Cmnd_Alias WGADMIN_CMDS = ${wg_path} show *, ${wgq_path} up /etc/wireguard/*.conf, ${wgq_path} down /etc/wireguard/*.conf
${user} ALL=(root) NOPASSWD: WGADMIN_CMDS
EOF
    chmod 440 "${tmp_sudoers}"

    if command -v "${INSTALL_VISUDO_BIN}" >/dev/null 2>&1; then
        if ! "${INSTALL_VISUDO_BIN}" -cf "${tmp_sudoers}" >/dev/null 2>&1; then
            inst_error "La regla sudoers falló la validación de '${INSTALL_VISUDO_BIN} -cf'. No se aplicó ningún cambio."
            return 1
        fi
    else
        inst_error "No se encontró '${INSTALL_VISUDO_BIN}'; por seguridad no se instalará sudoers sin validar."
        return 1
    fi

    inst_run_privileged mkdir -p -- "${INSTALL_SUDOERS_DIR}"
    inst_run_privileged cp -- "${tmp_sudoers}" "${target_file}"
    inst_run_privileged chmod 440 -- "${target_file}"
    if [[ "${INSTALL_NO_SUDO}" != "1" ]]; then
        inst_run_privileged chown root:root -- "${target_file}" 2>/dev/null || true
    fi
    inst_ok "Regla sudoers validada e instalada en ${target_file} (permisos 440)."
    return 0
}

# Elimina la regla sudoers si existe
inst_remove_sudoers() {
    local user="${INSTALL_TARGET_USER}"
    local target_file="${INSTALL_SUDOERS_DIR}/admin-wireguard-${user}"
    if [[ -f "${target_file}" ]] || inst_run_privileged test -f "${target_file}" 2>/dev/null; then
        inst_run_privileged rm -f -- "${target_file}"
        inst_ok "Regla sudoers eliminada: ${target_file}"
    fi
}

# Instala o actualiza un entorno aislado (dev | pre | pro)
inst_action_install_or_update() {
    local env="$1"
    local is_update="${2:-0}"

    inst_validate_env "${env}" || return 1

    local cmd_name install_dir wrapper_path
    cmd_name="$(inst_cmd_name_for_env "${env}")"
    install_dir="${INSTALL_SHARE_BASE}/${env}"
    wrapper_path="${INSTALL_BIN_DIR}/${cmd_name}"

    if [[ "${is_update}" == "1" ]]; then
        inst_info "Actualizando ${INSTALLER_APP} (entorno: ${env} → comando: ${cmd_name})..."
    else
        inst_info "Instalando ${INSTALLER_APP} (entorno: ${env} → comando: ${cmd_name})..."
    fi

    # 1. Verificar / instalar dependencias oficiales de WireGuard
    inst_check_dependencies 1 || true

    # 2. Descargar o copiar código fuente a staging temporal
    local stage_dir
    stage_dir="$(umask 077 && mktemp -d "${TMPDIR:-/tmp}/wgadmin_stage.XXXXXX")"
    INSTALL_TMP_DIRS+=("${stage_dir}")
    inst_fetch_source "${env}" "${stage_dir}" || return 1

    # 3. Instalar en directorio aislado con permisos limpios
    mkdir -p -- "${install_dir}" "${INSTALL_BIN_DIR}"
    rm -rf -- "${install_dir:?}/bin" "${install_dir:?}/lib"
    cp -R "${stage_dir}/bin" "${install_dir}/bin"
    cp -R "${stage_dir}/lib" "${install_dir}/lib"
    chmod 755 "${install_dir}/bin/wgadmin"
    chmod 644 "${install_dir}/lib/"*.sh

    # 4. Crear wrapper ejecutable en ~/.local/bin que fija WGADMIN_ENV
    cat > "${wrapper_path}" <<EOF
#!/usr/bin/env bash
export WGADMIN_ENV="${env}"
export WGADMIN_ROOT="${install_dir}"
exec "${install_dir}/bin/wgadmin" "\$@"
EOF
    chmod 755 "${wrapper_path}"
    inst_ok "Instalado en ${install_dir} y expuesto como ${wrapper_path}."

    # 5. Garantizar ~/.local/bin en ~/.bashrc
    inst_ensure_bashrc_path

    # 6. Regla sudoers opcional (solo en install o si el usuario pasó --with-sudoers)
    if [[ "${INSTALL_SUDOERS_MODE}" == "yes" ]]; then
        inst_configure_sudoers || return 1
    elif [[ "${INSTALL_SUDOERS_MODE}" == "ask" && "${is_update}" == "0" ]]; then
        if inst_confirm "¿Deseas configurar una regla sudoers acotada para evitar pedir clave en wg/wg-quick?" "n"; then
            inst_configure_sudoers || inst_warn "No se configuró sudoers; podrás usarlo con sudo normal."
        fi
    fi

    # 7. Smoke test del comando instalado
    local ver_out
    ver_out="$("${wrapper_path}" --version 2>/dev/null || true)"
    if [[ -n "${ver_out}" ]]; then
        inst_ok "Verificación exitosa: ${ver_out}"
    else
        inst_error "El comando instalado no respondió correctamente a --version."
        return 1
    fi

    inst_info "Recarga tu terminal ('source ${INSTALL_BASHRC}') y ejecuta: ${cmd_name}"
    return 0
}

# Desinstala un entorno específico sin afectar a los otros entornos
inst_action_uninstall() {
    local env="$1"
    inst_validate_env "${env}" || return 1

    local cmd_name install_dir wrapper_path
    cmd_name="$(inst_cmd_name_for_env "${env}")"
    install_dir="${INSTALL_SHARE_BASE}/${env}"
    wrapper_path="${INSTALL_BIN_DIR}/${cmd_name}"

    inst_info "Desinstalando entorno '${env}' (${cmd_name})..."
    if [[ -e "${wrapper_path}" ]]; then
        rm -f -- "${wrapper_path}"
        inst_ok "Comando eliminado: ${wrapper_path}"
    else
        inst_warn "Comando no encontrado: ${wrapper_path}"
    fi

    if [[ -d "${install_dir}" ]]; then
        rm -rf -- "${install_dir}"
        inst_ok "Archivos eliminados: ${install_dir}"
    else
        inst_warn "Directorio de instalación no encontrado: ${install_dir}"
    fi

    # Si ya no queda ningún entorno instalado, ofrecer retirar sudoers
    local remaining=0 e
    for e in dev pre pro; do
        [[ -d "${INSTALL_SHARE_BASE}/${e}" ]] && remaining=$(( remaining + 1 ))
    done
    if [[ "${remaining}" -eq 0 ]]; then
        if [[ "${INSTALL_SUDOERS_MODE}" == "yes" ]] || [[ "${INSTALL_ASSUME_YES}" == "1" ]]; then
            inst_remove_sudoers
        elif [[ "${INSTALL_SUDOERS_MODE}" == "ask" ]]; then
            if inst_confirm "No quedan entornos instalados. ¿Eliminar también la regla sudoers (si existe)?" "s"; then
                inst_remove_sudoers
            fi
        fi
    fi

    inst_ok "Desinstalación del entorno '${env}' completada."
    return 0
}

# Diagnóstico del sistema e instalaciones activas
inst_action_check() {
    printf '%s▸ Diagnóstico de instalación — %s (v%s)%s\n' \
        "${IC_BOLD}${IC_CYAN}" "${INSTALLER_APP}" "${INSTALLER_VERSION}" "${IC_RESET}"
    inst_check_dependencies 0 || true

    local e cmd wp
    for e in dev pre pro; do
        cmd="$(inst_cmd_name_for_env "${e}")"
        wp="${INSTALL_BIN_DIR}/${cmd}"
        if [[ -x "${wp}" && -d "${INSTALL_SHARE_BASE}/${e}" ]]; then
            inst_ok "Entorno '${e}': instalado (${wp} → $("${wp}" --version 2>/dev/null || printf 'OK'))"
        else
            inst_info "Entorno '${e}': no instalado"
        fi
    done

    if [[ -f "${INSTALL_BASHRC}" ]] && grep -qF "# >>> admin-wireguard PATH >>>" "${INSTALL_BASHRC}"; then
        inst_ok "PATH configurado en ${INSTALL_BASHRC}"
    else
        inst_warn "PATH aún no configurado en ${INSTALL_BASHRC}"
    fi

    local sudo_file="${INSTALL_SUDOERS_DIR}/admin-wireguard-${INSTALL_TARGET_USER}"
    if [[ -f "${sudo_file}" ]]; then
        inst_ok "Regla sudoers presente: ${sudo_file}"
    else
        inst_info "Regla sudoers opcional no configurada"
    fi
    return 0
}

inst_show_help() {
    cat <<EOF
${INSTALLER_APP} installer v${INSTALLER_VERSION}

Uso:
  ./install.sh [install|update|uninstall|check] [opciones]

Opciones:
  --env <dev|pre|pro>    Entorno a gestionar (por defecto: pro)
                         pro -> wgadmin | pre -> wgadmin-pre | dev -> wgadmin-dev
  --repo <url>           URL del repositorio GitHub (SSH o HTTPS)
  --local [ruta]         Instalar/actualizar desde un directorio local (default: directorio del script)
  --install-deps         Instalar WireGuard automáticamente desde el repositorio oficial si falta
  --with-sudoers         Configurar regla sudoers acotada (validada con visudo -cf)
  --no-sudoers           Omitir configuración de sudoers sin preguntar
  -y, --yes              Aceptar confirmaciones automáticamente (modo no interactivo)
  -v, --version          Mostrar versión del instalador
  -h, --help             Mostrar esta ayuda
EOF
}

inst_main() {
    local script_dir=""
    if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
        script_dir="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
    else
        script_dir="$(pwd)"
    fi

    while [[ "$#" -gt 0 ]]; do
        case "$1" in
            install|update|uninstall|check)
                INSTALL_ACTION="$1"
                shift
                ;;
            --env|-e)
                INSTALL_ENV="${2:-}"
                shift 2
                ;;
            --repo|-r)
                INSTALL_REPO_URL="${2:-}"
                shift 2
                ;;
            --local|-l)
                if [[ -n "${2:-}" && "${2}" != -* ]]; then
                    INSTALL_LOCAL_PATH="$2"
                    shift 2
                else
                    INSTALL_LOCAL_PATH="${script_dir}"
                    shift
                fi
                ;;
            --install-deps)
                INSTALL_DEPS_AUTO=1
                shift
                ;;
            --with-sudoers)
                INSTALL_SUDOERS_MODE="yes"
                shift
                ;;
            --no-sudoers)
                INSTALL_SUDOERS_MODE="no"
                shift
                ;;
            -y|--yes)
                INSTALL_ASSUME_YES=1
                shift
                ;;
            -v|--version)
                printf '%s-installer %s\n' "${INSTALLER_APP}" "${INSTALLER_VERSION}"
                return 0
                ;;
            -h|--help)
                inst_show_help
                return 0
                ;;
            *)
                inst_error "Opción desconocida: $1 (usa --help)."
                return 1
                ;;
        esac
    done

    case "${INSTALL_ACTION}" in
        install)   inst_action_install_or_update "${INSTALL_ENV}" 0 ;;
        update)    inst_action_install_or_update "${INSTALL_ENV}" 1 ;;
        uninstall) inst_action_uninstall "${INSTALL_ENV}" ;;
        check)     inst_action_check ;;
        *)
            inst_error "Acción inválida: ${INSTALL_ACTION}"
            return 1
            ;;
    esac
}

if [[ -z "${BASH_SOURCE[0]:-}" ]] || [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    inst_main "$@"
fi
