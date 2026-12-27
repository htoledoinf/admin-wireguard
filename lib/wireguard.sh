# shellcheck shell=bash
# Operaciones principales de WireGuard: listar, activar, desactivar, conflictos y status.

# Devuelve lista ordenada de nombres de perfiles (*.conf válidos en WGADMIN_WG_DIR)
wg_list_profiles() {
    local raw_files=""
    if [[ -d "${WGADMIN_WG_DIR}" && -r "${WGADMIN_WG_DIR}" ]]; then
        raw_files="$(find "${WGADMIN_WG_DIR}" -maxdepth 1 -type f -name '*.conf' -printf '%f\n' 2>/dev/null | sort || true)"
    else
        raw_files="$(sec_run_privileged find "${WGADMIN_WG_DIR}" -maxdepth 1 -type f -name '*.conf' -printf '%f\n' 2>/dev/null | sort || true)"
    fi

    local file name
    while IFS= read -r file; do
        [[ -z "${file}" ]] && continue
        name="${file%.conf}"
        if sec_validate_profile_name "${name}"; then
            printf '%s\n' "${name}"
        fi
    done <<< "${raw_files}"
}

# Verifica si existe el archivo .conf para el perfil
wg_profile_exists() {
    local iface="$1"
    local conf_path
    conf_path="$(sec_profile_path "${iface}")" || return 1
    if [[ -f "${conf_path}" ]]; then
        return 0
    fi
    sec_run_privileged test -f "${conf_path}" 2>/dev/null
}

# Devuelve interfaces WireGuard activas (una por línea)
wg_active_interfaces() {
    local output
    output="$(sec_run_privileged "${WG_BIN}" show interfaces 2>/dev/null || true)"
    if [[ -z "${output}" ]]; then
        return 0
    fi
    printf '%s\n' "${output}" | tr '[:space:]' '\n' | sed '/^$/d' | sort -u
}

# Comprueba si una interfaz específica está activa
wg_is_active() {
    local target="$1"
    local iface
    while IFS= read -r iface; do
        [[ "${iface}" == "${target}" ]] && return 0
    done < <(wg_active_interfaces)
    return 1
}

# Resumen legible de túneles activos para el banner superior
wg_active_summary() {
    local active_list
    active_list="$(wg_active_interfaces)"
    if [[ -z "${active_list}" ]]; then
        printf '%sninguno%s' "${C_DIM}" "${C_RESET}"
        return 0
    fi
    local joined
    joined="$(printf '%s\n' "${active_list}" | paste -sd ', ' -)"
    printf '%s● %s%s' "${C_GREEN}${C_BOLD}" "${joined}" "${C_RESET}"
}

# Detecta si un perfil declara ruta por defecto (0.0.0.0/0 o ::/0)
wg_profile_has_default_route() {
    local iface="$1"
    local conf_path content
    conf_path="$(sec_profile_path "${iface}")" || return 1
    content="$(sec_read_conf_file "${conf_path}" 2>/dev/null || true)"
    printf '%s\n' "${content}" | grep -Eq '^[[:space:]]*AllowedIPs[[:space:]]*=.*(0\.0\.0\.0/0|::/0)'
}

# Obtiene el primer Endpoint declarado en un perfil (para mostrar en listado)
wg_profile_endpoint() {
    local iface="$1"
    local conf_path content ep
    conf_path="$(sec_profile_path "${iface}")" || return 1
    content="$(sec_read_conf_file "${conf_path}" 2>/dev/null || true)"
    ep="$(printf '%s\n' "${content}" | awk -F'=' '
        /^[[:space:]]*Endpoint[[:space:]]*=/ {
            val = $2
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
            print val
            exit
        }
    ')"
    printf '%s' "${ep:-N/D}"
}

# Comando: listar perfiles
wg_cmd_list() {
    ui_section "Perfiles WireGuard disponibles (${WGADMIN_WG_DIR})"
    local profiles active_list
    profiles="$(wg_list_profiles)"
    active_list="$(wg_active_interfaces)"

    if [[ -z "${profiles}" ]]; then
        ui_info "No se encontraron perfiles (*.conf) en ${WGADMIN_WG_DIR}."
        ui_info "Usa 'Crear perfil' o 'Importar perfil' para agregar uno."
        return 0
    fi

    printf '%s%-4s %-16s %-13s %-14s %s%s\n' \
        "${C_BOLD}" "#" "PERFIL" "ESTADO" "RUTA" "ENDPOINT" "${C_RESET}"
    ui_hr

    local idx=0 name state_str route_str ep
    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        idx=$(( idx + 1 ))
        if printf '%s\n' "${active_list}" | grep -qxF "${name}"; then
            state_str="${C_GREEN}${C_BOLD}● ACTIVO${C_RESET}   "
        else
            state_str="${C_DIM}○ inactivo${C_RESET} "
        fi

        if wg_profile_has_default_route "${name}"; then
            route_str="Full-tunnel"
        else
            route_str="Split-tunnel"
        fi
        ep="$(wg_profile_endpoint "${name}")"
        printf '%-4d %-16s %s  %-14s %s\n' "${idx}" "${name}" "${state_str}" "${route_str}" "${ep}"
    done <<< "${profiles}"
    return 0
}

# Selector interactivo de perfil en ventana limpia (paginado 1..9, pulsación directa 1 tecla sin Enter)
# Uso: wg_select_profile [titulo] [all|active|inactive] [allow_all_option: 0|1]
wg_select_profile() {
    local prompt_title="${1:-Selecciona un perfil}"
    local filter="${2:-all}" # all | active | inactive
    local allow_all_opt="${3:-0}"
    local -a items=()
    local profiles active_list name is_act

    profiles="$(wg_list_profiles)"
    active_list="$(wg_active_interfaces)"

    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        is_act=0
        if printf '%s\n' "${active_list}" | grep -qxF "${name}"; then
            is_act=1
        fi
        case "${filter}" in
            active)   [[ "${is_act}" -eq 1 ]] && items+=("${name}") ;;
            inactive) [[ "${is_act}" -eq 0 ]] && items+=("${name}") ;;
            *)        items+=("${name}") ;;
        esac
    done <<< "${profiles}"

    if [[ "${#items[@]}" -eq 0 ]]; then
        case "${filter}" in
            active)   ui_warn "No hay túneles activos en este momento." >&2 ;;
            inactive) ui_warn "No hay perfiles inactivos disponibles." >&2 ;;
            *)        ui_warn "No hay perfiles disponibles en ${WGADMIN_WG_DIR}." >&2 ;;
        esac
        return 1
    fi

    local page=0 page_size=9 total="${#items[@]}"
    local total_pages=$(( (total + page_size - 1) / page_size ))
    local start end i idx status_tag choice=""

    while true; do
        ui_clear >&2
        ui_banner "$(wg_active_summary)" >&2
        if [[ "${total_pages}" -gt 1 ]]; then
            printf '\n%s▸ %s  %s(Página %d/%d)%s\n' \
                "${C_BOLD}${C_CYAN}" "${prompt_title}" "${C_DIM}" $(( page + 1 )) "${total_pages}" "${C_RESET}" >&2
        else
            printf '\n%s▸ %s%s\n' "${C_BOLD}${C_CYAN}" "${prompt_title}" "${C_RESET}" >&2
        fi
        ui_hr >&2

        start=$(( page * page_size ))
        end=$(( start + page_size ))
        (( end > total )) && end="${total}"

        i=1
        for (( idx = start; idx < end; idx++ )); do
            name="${items[${idx}]}"
            if printf '%s\n' "${active_list}" | grep -qxF "${name}"; then
                status_tag="${C_GREEN}${C_BOLD}● ACTIVO${C_RESET}"
            else
                status_tag="${C_DIM}○ inactivo${C_RESET}"
            fi
            printf '  %s%d)%s %-16s (%s)\n' "${C_CYAN}${C_BOLD}" "${i}" "${C_RESET}" "${name}" "${status_tag}" >&2
            i=$(( i + 1 ))
        done

        printf '\n' >&2
        ui_hr >&2
        if [[ "${allow_all_opt}" == "1" ]]; then
            printf '  %sa)%s Todos los túneles activos\n' "${C_BLUE}${C_BOLD}" "${C_RESET}" >&2
        fi
        if [[ "${total_pages}" -gt 1 ]]; then
            printf '  %s[<]%s Anterior    %s[>]%s Siguiente\n' "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" >&2
        fi
        printf '  %s0)%s Volver    %sx)%s Salir\n' "${C_DIM}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2

        choice="$(ui_read_key)" || return 1
        case "${choice}" in
            x|X)
                return "${WGADMIN_EXIT_APP_CODE}"
                ;;
            0|q|Q)
                return 1
                ;;
            a|A)
                if [[ "${allow_all_opt}" == "1" ]]; then
                    printf '__ALL__'
                    return 0
                fi
                ;;
            ">")
                if (( page + 1 < total_pages )); then
                    page=$(( page + 1 ))
                fi
                ;;
            "<")
                if (( page > 0 )); then
                    page=$(( page - 1 ))
                fi
                ;;
            [1-9])
                local pick=$(( start + choice - 1 ))
                if (( pick >= start && pick < end )); then
                    printf '%s' "${items[${pick}]}"
                    return 0
                fi
                ;;
            "")
                [[ ! -t 0 ]] && return 1
                ;;
        esac
    done
}

# Comando: activar túnel (con detección inteligente de otros túneles activos y confirmación S/N al cambiar)
wg_cmd_up() {
    local iface="${1:-}"
    local mode="${2:-ask}" # ask | switch | keep

    if [[ -z "${iface}" ]]; then
        local sel_rc=0
        iface="$(wg_select_profile "Selecciona el perfil a ACTIVAR" "inactive")" || sel_rc=$?
        if [[ "${sel_rc}" -eq "${WGADMIN_EXIT_APP_CODE}" ]]; then
            return "${WGADMIN_EXIT_APP_CODE}"
        fi
        [[ "${sel_rc}" -ne 0 ]] && return 1
    fi

    local conf_path
    conf_path="$(sec_profile_path "${iface}")" || return 1

    if ! wg_profile_exists "${iface}"; then
        ui_error "El perfil '${iface}' no existe en ${WGADMIN_WG_DIR}."
        return 1
    fi

    if wg_is_active "${iface}"; then
        ui_info "El túnel '${iface}' ya se encuentra activo."
        return 0
    fi

    # Detectar otros túneles activos y solicitar confirmación S/N para cambiar o mantener ambos
    local active_others other has_default_conflict=0
    active_others="$(wg_active_interfaces)"
    if [[ -n "${active_others}" ]]; then
        if wg_profile_has_default_route "${iface}"; then
            has_default_conflict=1
        else
            while IFS= read -r other; do
                [[ -z "${other}" ]] && continue
                if wg_profile_has_default_route "${other}"; then
                    has_default_conflict=1
                    break
                fi
            done <<< "${active_others}"
        fi

        local joined_others
        joined_others="$(printf '%s\n' "${active_others}" | paste -sd ', ' -)"
        ui_warn "Ya existe(n) túnel(es) activo(s): ${joined_others}."
        if [[ "${has_default_conflict}" -eq 1 ]]; then
            ui_warn "Posible conflicto de ruta por defecto (0.0.0.0/0) o DNS al mantener múltiples túneles activos."
        fi

        if [[ "${mode}" == "ask" ]]; then
            if ui_confirm "¿Desactivar '${joined_others}' y cambiar a '${iface}'?" "n"; then
                mode="switch"
            elif ui_confirm "¿Mantener '${joined_others}' activo y levantar también '${iface}'?" "n"; then
                mode="keep"
            else
                ui_info "Activación cancelada."
                return 0
            fi
        fi

        if [[ "${mode}" == "switch" ]]; then
            while IFS= read -r other; do
                [[ -z "${other}" ]] && continue
                logs_record_tunnel "${other}" "WARN" "Desactivando túnel previo para activar '${iface}'"
                wg_cmd_down "${other}" "1" || ui_warn "No se pudo desactivar '${other}', continuando..."
            done <<< "${active_others}"
        fi
    fi

    ui_info "Activando túnel '${iface}'..."
    local output rc=0
    output="$(sec_run_privileged "${WG_QUICK_BIN}" up "${conf_path}" 2>&1)" || rc=$?

    if [[ -n "${output}" ]]; then
        if [[ "${rc}" -eq 0 ]]; then
            logs_record_tunnel "${iface}" "INFO" "${output}"
        else
            logs_record_tunnel "${iface}" "ERROR" "${output}"
        fi
    fi

    if [[ "${rc}" -eq 0 ]]; then
        logs_record_tunnel "${iface}" "INFO" "Túnel '${iface}' activado correctamente."
        ui_ok "Túnel '${iface}' activado correctamente."
        return 0
    else
        logs_record_tunnel "${iface}" "ERROR" "Fallo al activar túnel '${iface}' (código ${rc})."
        ui_error "Error al activar '${iface}' (código ${rc}):"
        printf '%s\n' "${output}" | sec_redact_secrets >&2
        return "${rc}"
    fi
}

# Comando: desactivar túnel (solicita confirmación S/N salvo que skip_confirm=1)
wg_cmd_down() {
    local iface="${1:-}"
    local skip_confirm="${2:-1}"

    if [[ -z "${iface}" ]]; then
        local sel_rc=0
        iface="$(wg_select_profile "Selecciona el perfil a DESACTIVAR" "active")" || sel_rc=$?
        if [[ "${sel_rc}" -eq "${WGADMIN_EXIT_APP_CODE}" ]]; then
            return "${WGADMIN_EXIT_APP_CODE}"
        fi
        [[ "${sel_rc}" -ne 0 ]] && return 1
        skip_confirm=0
    fi

    local conf_path
    conf_path="$(sec_profile_path "${iface}")" || return 1

    if ! wg_is_active "${iface}"; then
        ui_warn "El túnel '${iface}' no está activo."
        return 0
    fi

    if [[ "${skip_confirm}" != "1" ]]; then
        if ! ui_confirm "¿Confirmas DESACTIVAR el túnel '${iface}'?" "n"; then
            ui_info "Desactivación cancelada."
            return 0
        fi
    fi

    ui_info "Desactivando túnel '${iface}'..."
    local output rc=0
    output="$(sec_run_privileged "${WG_QUICK_BIN}" down "${conf_path}" 2>&1)" || rc=$?

    if [[ -n "${output}" ]]; then
        if [[ "${rc}" -eq 0 ]]; then
            logs_record_tunnel "${iface}" "INFO" "${output}"
        else
            logs_record_tunnel "${iface}" "ERROR" "${output}"
        fi
    fi

    if [[ "${rc}" -eq 0 ]]; then
        logs_record_tunnel "${iface}" "INFO" "Túnel '${iface}' desactivado correctamente."
        ui_ok "Túnel '${iface}' desactivado correctamente."
        return 0
    else
        logs_record_tunnel "${iface}" "ERROR" "Fallo al desactivar túnel '${iface}' (código ${rc})."
        ui_error "Error al desactivar '${iface}' (código ${rc}):"
        printf '%s\n' "${output}" | sec_redact_secrets >&2
        return "${rc}"
    fi
}

# Muestra el detalle de estado, tráfico y últimas 10 líneas de log de un túnel activo
wg_print_tunnel_status() {
    local iface="$1"
    local log_lines="${2:-${WGADMIN_DEFAULT_LOG_LINES}}"
    local dump_output
    dump_output="$(sec_run_privileged "${WG_BIN}" show "${iface}" dump 2>/dev/null || true)"

    if [[ -z "${dump_output}" ]]; then
        ui_warn "No se pudo leer estado en vivo para '${iface}'."
        return 1
    fi

    local iface_line pubkey listen_port
    iface_line="$(printf '%s\n' "${dump_output}" | head -n 1)"
    IFS=$'\t' read -r _ pubkey listen_port _ <<< "${iface_line}"

    local ip_addrs="N/D"
    if command -v "${IP_BIN}" >/dev/null 2>&1; then
        local found_ips
        found_ips="$("${IP_BIN}" -o addr show dev "${iface}" 2>/dev/null | awk '{print $4}' | paste -sd ', ' - || true)"
        [[ -n "${found_ips}" ]] && ip_addrs="${found_ips}"
    fi

    printf '\n%s╭─ Túnel: %s (%s● ACTIVO%s) ────────────────────────────────%s\n' \
        "${C_CYAN}" "${iface}" "${C_GREEN}${C_BOLD}" "${C_CYAN}" "${C_RESET}"
    printf '  %-18s %s\n' "Interfaz:" "${iface}"
    printf '  %-18s %s\n' "IP asignada:" "${ip_addrs}"
    printf '  %-18s %s\n' "Clave pública:" "${pubkey:-N/D}"
    printf '  %-18s %s\n' "Puerto escucha:" "${listen_port:-N/D}"

    local peer_lines
    peer_lines="$(printf '%s\n' "${dump_output}" | tail -n +2)"
    if [[ -n "${peer_lines}" ]]; then
        local p_pub _p_psk p_ep p_allowed p_hs p_rx p_tx p_ka
        local rx_fmt tx_fmt hs_fmt
        while IFS=$'\t' read -r p_pub _p_psk p_ep p_allowed p_hs p_rx p_tx p_ka; do
            [[ -z "${p_pub}" ]] && continue
            rx_fmt="$(ui_format_bytes "${p_rx:-0}")"
            tx_fmt="$(ui_format_bytes "${p_tx:-0}")"
            hs_fmt="$(ui_format_handshake "${p_hs:-0}")"
            ui_hr
            printf '  %-18s %s\n' "Peer PublicKey:" "${p_pub}"
            printf '  %-18s %s\n' "Endpoint:" "${p_ep:-(ninguno)}"
            printf '  %-18s %s\n' "Allowed IPs:" "${p_allowed:-N/D}"
            printf '  %-18s %s\n' "Último Handshake:" "${hs_fmt}"
            printf '  %-18s %s↓ %s%s (%s B)  |  %s↑ %s%s (%s B)\n' \
                "Tráfico:" \
                "${C_GREEN}" "${rx_fmt}" "${C_RESET}" "${p_rx:-0}" \
                "${C_BLUE}" "${tx_fmt}" "${C_RESET}" "${p_tx:-0}"
            if [[ -n "${p_ka}" && "${p_ka}" != "off" && "${p_ka}" != "0" ]]; then
                printf '  %-18s cada %ss\n' "Keepalive:" "${p_ka}"
            fi
        done <<< "${peer_lines}"
    fi

    ui_hr
    printf '  %sLogs recientes del túnel activo '\''%s'\'' (últimas %s líneas):%s\n' \
        "${C_BOLD}" "${iface}" "${log_lines}" "${C_RESET}"
    logs_print_formatted "${iface}" "${log_lines}"
    printf '%s╰──────────────────────────────────────────────────────────────╯%s\n' "${C_CYAN}" "${C_RESET}"
    return 0
}

# Resuelve un selector (número 1..N de la lista o nombre de perfil) a un nombre de perfil válido
wg_resolve_profile_selector() {
    local input="${1:-}"
    if [[ -z "${input}" || "${input}" == "0" ]]; then
        return 1
    fi

    if [[ "${input}" =~ ^[0-9]+$ ]]; then
        local -a all_profiles=()
        local p
        while IFS= read -r p; do
            [[ -z "${p}" ]] && continue
            all_profiles+=("${p}")
        done < <(wg_list_profiles)

        if (( input >= 1 && input <= ${#all_profiles[@]} )); then
            printf '%s' "${all_profiles[$((input - 1))]}"
            return 0
        fi
        ui_error "Número de perfil fuera de rango: '${input}'."
        return 1
    fi

    if sec_validate_profile_name "${input}" && wg_profile_exists "${input}"; then
        printf '%s' "${input}"
        return 0
    fi
    ui_error "Perfil no encontrado o inválido: '${input}'."
    return 1
}

# Comando: alternar estado en ventana limpia (Activar directo; Desactivar o Cambiar pide confirmación S/N)
wg_cmd_toggle() {
    local selector="${1:-}"
    local mode="${2:-ask}"
    local skip_down_confirm="${3:-0}"
    local iface=""

    if [[ -z "${selector}" ]]; then
        local sel_rc=0
        iface="$(wg_select_profile "Activar / Desactivar túnel — pulsa el número" "all" "0")" || sel_rc=$?
        if [[ "${sel_rc}" -eq "${WGADMIN_EXIT_APP_CODE}" ]]; then
            return "${WGADMIN_EXIT_APP_CODE}"
        fi
        [[ "${sel_rc}" -ne 0 ]] && return 0
        ui_clear
        ui_banner "$(wg_active_summary)"
        printf '\n'
    else
        iface="$(wg_resolve_profile_selector "${selector}")" || return 1
    fi

    if wg_is_active "${iface}"; then
        wg_cmd_down "${iface}" "${skip_down_confirm}"
    else
        wg_cmd_up "${iface}" "${mode}"
    fi
}

# Comando: status general o de un túnel activo específico
wg_cmd_status() {
    local target="${1:-}"
    local log_lines="${2:-${WGADMIN_DEFAULT_LOG_LINES}}"

    ui_section "Estado, Tráfico y Logs de WireGuard"

    if [[ -n "${target}" ]]; then
        sec_validate_profile_name "${target}" || {
            ui_error "Nombre de perfil inválido: '${target}'."
            return 1
        }
        if ! wg_is_active "${target}"; then
            ui_warn "El túnel '${target}' no está activo actualmente."
            printf '  %sÚltimos registros del túnel '\''%s'\'' (diagnóstico):%s\n' "${C_DIM}" "${target}" "${C_RESET}"
            logs_print_formatted "${target}" "${log_lines}"
            return 0
        fi
        wg_print_tunnel_status "${target}" "${log_lines}"
        return $?
    fi

    local active_list iface
    active_list="$(wg_active_interfaces)"
    if [[ -z "${active_list}" ]]; then
        ui_info "No hay túneles WireGuard activos en este momento."
        return 0
    fi

    while IFS= read -r iface; do
        [[ -z "${iface}" ]] && continue
        wg_print_tunnel_status "${iface}" "${log_lines}"
    done <<< "${active_list}"
    return 0
}
