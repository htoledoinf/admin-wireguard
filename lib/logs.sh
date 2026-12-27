# shellcheck shell=bash
# Gestión de logs por túnel activo (captura de wg-quick + consulta journalctl/dmesg).

logs_ensure_dir() {
    mkdir -p -- "${WGADMIN_LOG_DIR}"
    chmod 700 -- "${WGADMIN_LOG_DIR}" 2>/dev/null || true
}

logs_file_for_tunnel() {
    local iface="$1"
    if ! sec_validate_profile_name "${iface}"; then
        return 1
    fi
    printf '%s/%s.log' "${WGADMIN_LOG_DIR}" "${iface}"
}

# Registra líneas de actividad o salida de wg-quick para un túnel (siempre redactando secretos)
logs_record_tunnel() {
    local iface="$1"
    local level="$2"
    local message="$3"
    if ! sec_validate_profile_name "${iface}"; then
        return 1
    fi
    logs_ensure_dir
    local log_file timestamp sanitized line
    log_file="$(logs_file_for_tunnel "${iface}")"
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"

    # Garantizar archivo con permisos 600
    if [[ ! -f "${log_file}" ]]; then
        ( umask 077 && : > "${log_file}" )
    fi
    chmod 600 -- "${log_file}" 2>/dev/null || true

    sanitized="$(sec_redact_secrets "${message}")"
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        printf '[%s] [%s] [%s] %s\n' "${timestamp}" "${level}" "${iface}" "${line}" >> "${log_file}"
    done <<< "${sanitized}"
}

# Obtiene las últimas N líneas (por defecto 10) de logs EXCLUSIVAMENTE del túnel indicado,
# combinando la salida registrada de wg-quick y los eventos del sistema (journalctl / dmesg).
logs_get_active_tunnel_logs() {
    local iface="$1"
    local max_lines="${2:-${WGADMIN_DEFAULT_LOG_LINES}}"
    if ! sec_validate_profile_name "${iface}"; then
        ui_error "Interfaz inválida para consulta de logs: '${iface}'."
        return 1
    fi
    if ! [[ "${max_lines}" =~ ^[0-9]+$ ]] || [[ "${max_lines}" -le 0 ]]; then
        max_lines=10
    fi

    local combined=""
    local log_file sys_logs dmesg_logs
    log_file="$(logs_file_for_tunnel "${iface}")"

    # 1. Logs capturados por wgadmin para este túnel (salida directa de wg-quick up/down)
    if [[ -f "${log_file}" && -s "${log_file}" ]]; then
        combined+="$(tail -n "${max_lines}" -- "${log_file}")"$'\n'
    fi

    # 2. Logs de systemd/journalctl filtrados para wg-quick@<iface> o mensajes que mencionen <iface>
    if command -v "${JOURNALCTL_BIN}" >/dev/null 2>&1; then
        sys_logs="$("${JOURNALCTL_BIN}" -n "${max_lines}" --no-pager -u "wg-quick@${iface}" 2>/dev/null | grep -v '^-- ' || true)"
        if [[ -n "${sys_logs}" ]]; then
            combined+="${sys_logs}"$'\n'
        fi
    fi

    # 3. Logs de kernel (dmesg) filtrados por wireguard e interfaz activa (si están accesibles)
    if command -v "${DMESG_BIN}" >/dev/null 2>&1; then
        dmesg_logs="$("${DMESG_BIN}" -T 2>/dev/null | grep -iE "wireguard.*${iface}|${iface}.*wireguard" | tail -n "${max_lines}" || true)"
        if [[ -n "${dmesg_logs}" ]]; then
            combined+="${dmesg_logs}"$'\n'
        fi
    fi

    if [[ -z "${combined//[[:space:]]/}" ]]; then
        return 0
    fi

    printf '%s' "${combined}" | sed '/^[[:space:]]*$/d' | sec_redact_secrets | tail -n "${max_lines}"
}

# Imprime las líneas de log resaltando posibles conflictos de activación
logs_print_formatted() {
    local iface="$1"
    local max_lines="${2:-${WGADMIN_DEFAULT_LOG_LINES}}"
    local output
    output="$(logs_get_active_tunnel_logs "${iface}" "${max_lines}")"

    if [[ -z "${output}" ]]; then
        ui_info "Sin eventos recientes registrados para el túnel '${iface}'."
        return 0
    fi

    local line
    while IFS= read -r line; do
        if [[ "${line}" =~ (ERROR|FAIL|FAILED|RTNETLINK|conflict|already\ exists|resolvconf|Cannot\ find|Permission\ denied|Unable) ]]; then
            printf '  %s%s%s\n' "${C_RED}" "${line}" "${C_RESET}"
        elif [[ "${line}" =~ (WARN|WARNING|reemplaz|desactiv) ]]; then
            printf '  %s%s%s\n' "${C_YELLOW}" "${line}" "${C_RESET}"
        else
            printf '  %s%s%s\n' "${C_DIM}" "${line}" "${C_RESET}"
        fi
    done <<< "${output}"
}
