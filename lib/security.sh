# shellcheck shell=bash
# Controles de seguridad: validación estricta, elevación granular con sudo,
# temporales protegidos (chmod 600 + shred) y redacción de secretos.

# Valida un nombre de perfil/interfaz WireGuard (IFNAMSIZ <= 15, sin traversal ni metacaracteres)
sec_validate_profile_name() {
    local name="${1:-}"
    if [[ -z "${name}" ]]; then
        return 1
    fi
    if [[ "${name}" == *".."* ]] || [[ "${name}" == *"/"* ]] || [[ "${name}" == *"\\"* ]]; then
        return 1
    fi
    if [[ "${name}" =~ ^[a-zA-Z0-9][a-zA-Z0-9_=+.-]{0,14}$ ]]; then
        return 0
    fi
    return 1
}

# Devuelve la ruta absoluta segura del .conf para un perfil validado
sec_profile_path() {
    local name="${1:-}"
    if ! sec_validate_profile_name "${name}"; then
        ui_error "Nombre de perfil inválido: '${name}'. Usa 1-15 caracteres alfanuméricos (sin rutas ni espacios)."
        return 1
    fi
    printf '%s/%s.conf' "${WGADMIN_WG_DIR}" "${name}"
}

# Valida que una ruta de entrada/salida no esté vacía ni contenga saltos de línea
sec_validate_path() {
    local path="${1:-}"
    if [[ -z "${path}" ]]; then
        return 1
    fi
    if [[ "${path}" == *$'\n'* ]] || [[ "${path}" == *$'\r'* ]]; then
        return 1
    fi
    return 0
}

# Valida estructura básica y sintaxis de un archivo .conf de WireGuard
sec_validate_wg_conf_syntax() {
    local conf_file="${1:-}"
    if [[ -z "${conf_file}" ]] || [[ ! -f "${conf_file}" ]] || [[ ! -s "${conf_file}" ]]; then
        ui_error "El archivo de configuración no existe o está vacío."
        return 1
    fi

    local has_interface=0
    local has_private_key=0
    local has_peer=0
    local has_public_key=0
    local current_section=""
    local line_num=0
    local line trimmed key val

    while IFS= read -r line || [[ -n "${line}" ]]; do
        line_num=$(( line_num + 1 ))
        # Eliminar retorno de carro Windows si existe
        line="${line%$'\r'}"
        # Trim espacios iniciales y finales
        trimmed="${line#"${line%%[![:space:]]*}"}"
        trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"

        # Ignorar líneas vacías y comentarios
        if [[ -z "${trimmed}" ]] || [[ "${trimmed}" == \#* ]]; then
            continue
        fi

        if [[ "${trimmed}" =~ ^\[([A-Za-z]+)\]$ ]]; then
            current_section="${BASH_REMATCH[1]}"
            if [[ "${current_section}" == "Interface" ]]; then
                has_interface=1
            elif [[ "${current_section}" == "Peer" ]]; then
                has_peer=1
            else
                ui_error "Sección desconocida '[${current_section}]' en línea ${line_num}."
                return 1
            fi
            continue
        fi

        if [[ -z "${current_section}" ]]; then
            ui_error "Directiva fuera de sección [Interface]/[Peer] en línea ${line_num}."
            return 1
        fi

        if [[ "${trimmed}" != *"="* ]]; then
            ui_error "Sintaxis inválida (se esperaba 'Clave = Valor') en línea ${line_num}."
            return 1
        fi

        key="${trimmed%%=*}"
        val="${trimmed#*=}"
        key="${key%"${key##*[![:space:]]}"}"
        val="${val#"${val%%[![:space:]]*}"}"

        if [[ -z "${key}" ]] || [[ -z "${val}" ]]; then
            ui_error "Clave o valor vacío en línea ${line_num}."
            return 1
        fi

        if [[ "${current_section}" == "Interface" && "${key}" == "PrivateKey" ]]; then
            if [[ ! "${val}" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
                ui_error "PrivateKey con formato Base64 inválido en línea ${line_num}."
                return 1
            fi
            has_private_key=1
        fi

        if [[ "${current_section}" == "Peer" && "${key}" == "PublicKey" ]]; then
            if [[ ! "${val}" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
                ui_error "PublicKey con formato Base64 inválido en línea ${line_num}."
                return 1
            fi
            has_public_key=1
        fi

        if [[ "${current_section}" == "Peer" && "${key}" == "PresharedKey" ]]; then
            if [[ ! "${val}" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
                ui_error "PresharedKey con formato Base64 inválido en línea ${line_num}."
                return 1
            fi
        fi
    done < "${conf_file}"

    if [[ "${has_interface}" -ne 1 ]]; then
        ui_error "Falta la sección obligatoria [Interface]."
        return 1
    fi
    if [[ "${has_private_key}" -ne 1 ]]; then
        ui_error "Falta la directiva obligatoria PrivateKey en [Interface]."
        return 1
    fi
    if [[ "${has_peer}" -eq 1 && "${has_public_key}" -ne 1 ]]; then
        ui_error "Se declaró [Peer] sin una PublicKey válida."
        return 1
    fi
    return 0
}

# Valida formato básico de una clave WireGuard en Base64 (44 caracteres, termina en '=')
sec_validate_wg_key() {
    local key="${1:-}"
    [[ "${key}" =~ ^[A-Za-z0-9+/]{43}=$ ]]
}

# Redacta secretos desde stdin (única fuente de verdad para patrones sensibles)
_sec_redact_stream() {
    sed -E \
        -e 's/(PrivateKey[[:space:]]*=[[:space:]]*)[^[:space:]]+/\1[REDACTED]/Ig' \
        -e 's/(PresharedKey[[:space:]]*=[[:space:]]*)[^[:space:]]+/\1[REDACTED]/Ig' \
        -e 's/-----BEGIN[^-]*PRIVATE KEY-----/[REDACTED_PRIVATE_KEY]/g'
}

# Redacta secretos (PrivateKey, PresharedKey, bloques PEM) por argumento o stdin
sec_redact_secrets() {
    if [[ "$#" -gt 0 ]]; then
        printf '%s\n' "$*" | _sec_redact_stream
    else
        _sec_redact_stream
    fi
}

# Elevación granular con sudo solo cuando es necesario
sec_run_privileged() {
    if [[ "${WGADMIN_NO_SUDO}" == "1" ]] || [[ "${EUID}" -eq 0 ]]; then
        "$@"
    else
        "${SUDO_BIN}" -- "$@"
    fi
}

# Registra una ruta temporal en el manifiesto de sesión (funciona incluso desde subshells)
sec_register_temp() {
    local path="$1"
    ( umask 077 && printf '%s\n' "${path}" >> "${WGADMIN_TEMP_MANIFEST}" )
}

# Crea archivo temporal con permisos 600 y lo registra para borrado seguro al salir
sec_mktemp_file() {
    local prefix="${1:-wgadmin}"
    local tmp_path
    tmp_path="$(umask 077 && mktemp "${TMPDIR:-/tmp}/${prefix}.XXXXXX")"
    chmod 600 "${tmp_path}"
    sec_register_temp "${tmp_path}"
    printf '%s' "${tmp_path}"
}

# Crea directorio temporal con permisos 700 y lo registra para borrado seguro al salir
sec_mktemp_dir() {
    local prefix="${1:-wgadmin_dir}"
    local tmp_dir
    tmp_dir="$(umask 077 && mktemp -d "${TMPDIR:-/tmp}/${prefix}.XXXXXX")"
    chmod 700 "${tmp_dir}"
    sec_register_temp "${tmp_dir}"
    printf '%s' "${tmp_dir}"
}

# Borrado seguro de un archivo (shred si existe, fallback a rm -f)
sec_secure_delete_file() {
    local target="${1:-}"
    local privileged="${2:-0}"
    if [[ -z "${target}" ]]; then
        return 0
    fi
    if [[ "${privileged}" == "1" ]]; then
        if command -v shred >/dev/null 2>&1; then
            sec_run_privileged shred -u -- "${target}" 2>/dev/null || sec_run_privileged rm -f -- "${target}"
        else
            sec_run_privileged rm -f -- "${target}"
        fi
    else
        if [[ -f "${target}" ]]; then
            if command -v shred >/dev/null 2>&1; then
                shred -u -- "${target}" 2>/dev/null || rm -f -- "${target}"
            else
                rm -f -- "${target}"
            fi
        fi
    fi
}

# Limpia todos los archivos y directorios temporales registrados en la sesión
sec_cleanup_temps() {
    if [[ ! -f "${WGADMIN_TEMP_MANIFEST}" ]]; then
        return 0
    fi
    local item
    while IFS= read -r item; do
        [[ -z "${item}" ]] && continue
        if [[ -f "${item}" ]]; then
            sec_secure_delete_file "${item}" 0
        elif [[ -d "${item}" ]]; then
            find "${item}" -type f -exec rm -f -- {} + 2>/dev/null || true
            rm -rf -- "${item}" 2>/dev/null || true
        fi
    done < "${WGADMIN_TEMP_MANIFEST}"
    rm -f -- "${WGADMIN_TEMP_MANIFEST}" 2>/dev/null || true
}

# Instala un archivo .conf de origen hacia /etc/wireguard con permisos estrictos 600
sec_install_conf_file() {
    local src_file="$1"
    local dest_file="$2"
    sec_run_privileged mkdir -p -- "${WGADMIN_WG_DIR}"
    sec_run_privileged chmod 700 -- "${WGADMIN_WG_DIR}" 2>/dev/null || true
    sec_run_privileged cp -- "${src_file}" "${dest_file}"
    sec_run_privileged chmod 600 -- "${dest_file}"
    if [[ "${WGADMIN_NO_SUDO}" != "1" ]] && [[ "${EUID}" -eq 0 || -n "$(command -v "${SUDO_BIN}" 2>/dev/null || true)" ]]; then
        sec_run_privileged chown root:root -- "${dest_file}" 2>/dev/null || true
    fi
}

# Lee un archivo .conf (usando sudo solo si no es legible por el usuario actual)
sec_read_conf_file() {
    local conf_file="$1"
    if [[ -r "${conf_file}" ]]; then
        cat -- "${conf_file}"
    else
        sec_run_privileged cat -- "${conf_file}"
    fi
}
