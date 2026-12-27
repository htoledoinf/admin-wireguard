# shellcheck shell=bash
# Gestión de ciclo de vida de perfiles WireGuard: Crear, Modificar y Eliminar.

# Crea un respaldo automático en WGADMIN_BACKUP_DIR con permisos 600
profiles_backup_conf() {
    local iface="$1"
    local conf_path backup_file
    conf_path="$(sec_profile_path "${iface}")" || return 1
    mkdir -p -- "${WGADMIN_BACKUP_DIR}"
    chmod 700 -- "${WGADMIN_BACKUP_DIR}" 2>/dev/null || true
    backup_file="${WGADMIN_BACKUP_DIR}/${iface}_$(date '+%Y%m%d_%H%M%S').conf.bak"
    ( umask 077 && sec_read_conf_file "${conf_path}" > "${backup_file}" )
    chmod 600 -- "${backup_file}"
    printf '%s' "${backup_file}"
}

# Asistente guiado para Crear un nuevo perfil cliente WireGuard
profiles_cmd_create() {
    local preset_name="${1:-}"
    ui_section "Crear nuevo perfil WireGuard (asistente guiado)"

    local name="${preset_name}"
    if [[ -z "${name}" ]]; then
        name="$(ui_prompt "Nombre del perfil (ej. casa, trabajo, max 15 chars)")"
    fi
    if ! sec_validate_profile_name "${name}"; then
        ui_error "Nombre inválido '${name}'. Usa 1-15 caracteres alfanuméricos, '.', '_', '-' o '+'."
        return 1
    fi

    local conf_path
    conf_path="$(sec_profile_path "${name}")" || return 1
    if wg_profile_exists "${name}"; then
        ui_error "Ya existe un perfil llamado '${name}' en ${WGADMIN_WG_DIR}."
        return 1
    fi

    # Paso 1: PrivateKey (generada o pegada)
    local private_key="" public_key="" key_mode=""
    printf '\n%sClave privada del cliente:%s\n' "${C_BOLD}" "${C_RESET}"
    printf '  %s1)%s Generar nuevo par de llaves automáticamente (%s genkey / pubkey)\n' "${C_CYAN}" "${C_RESET}" "${WG_BIN}"
    printf '  %s2)%s Pegar una PrivateKey existente\n' "${C_CYAN}" "${C_RESET}"
    key_mode="$(ui_prompt "Elige opción" "1")"

    if [[ "${key_mode}" == "1" ]]; then
        private_key="$("${WG_BIN}" genkey 2>/dev/null || true)"
        if ! sec_validate_wg_key "${private_key}"; then
            ui_error "No se pudo generar una PrivateKey válida con '${WG_BIN} genkey'."
            return 1
        fi
        public_key="$(printf '%s' "${private_key}" | "${WG_BIN}" pubkey 2>/dev/null || true)"
        ui_ok "Par de llaves generado correctamente."
    elif [[ "${key_mode}" == "2" ]]; then
        private_key="$(ui_prompt_secret "Pega la PrivateKey (Base64)")"
        if ! sec_validate_wg_key "${private_key}"; then
            ui_error "La PrivateKey ingresada no tiene un formato Base64 válido de WireGuard (44 chars)."
            return 1
        fi
        public_key="$(printf '%s' "${private_key}" | "${WG_BIN}" pubkey 2>/dev/null || true)"
    else
        ui_error "Opción de clave inválida."
        return 1
    fi

    # Paso 2: Parámetros de [Interface]
    local address dns
    address="$(ui_prompt "Address IP del cliente (ej. 10.0.0.2/32)")"
    if [[ -z "${address}" ]]; then
        ui_error "Address es obligatorio."
        return 1
    fi
    dns="$(ui_prompt "DNS (opcional, ej. 1.1.1.1, 9.9.9.9 — Enter para omitir)")"

    # Paso 3: Parámetros de [Peer] (servidor)
    local peer_pub peer_psk endpoint allowed_ips keepalive
    peer_pub="$(ui_prompt "PublicKey del servidor (Peer)")"
    if ! sec_validate_wg_key "${peer_pub}"; then
        ui_error "PublicKey del servidor inválida (debe ser Base64 WireGuard de 44 caracteres)."
        return 1
    fi
    peer_psk="$(ui_prompt_secret "PresharedKey (opcional — Enter para omitir)")"
    if [[ -n "${peer_psk}" ]] && ! sec_validate_wg_key "${peer_psk}"; then
        ui_error "PresharedKey inválida."
        return 1
    fi
    endpoint="$(ui_prompt "Endpoint del servidor (host:puerto, ej. vpn.ejemplo.com:51820)")"
    if [[ -z "${endpoint}" ]]; then
        ui_error "Endpoint es obligatorio."
        return 1
    fi
    allowed_ips="$(ui_prompt "AllowedIPs" "0.0.0.0/0, ::/0")"
    keepalive="$(ui_prompt "PersistentKeepalive en segundos (0 para desactivar)" "25")"

    # Generar archivo temporal seguro
    local tmp_conf
    tmp_conf="$(sec_mktemp_file "wg_create_${name}")"
    {
        printf '[Interface]\n'
        printf 'PrivateKey = %s\n' "${private_key}"
        printf 'Address = %s\n' "${address}"
        if [[ -n "${dns}" ]]; then
            printf 'DNS = %s\n' "${dns}"
        fi
        printf '\n[Peer]\n'
        printf 'PublicKey = %s\n' "${peer_pub}"
        if [[ -n "${peer_psk}" ]]; then
            printf 'PresharedKey = %s\n' "${peer_psk}"
        fi
        printf 'Endpoint = %s\n' "${endpoint}"
        printf 'AllowedIPs = %s\n' "${allowed_ips}"
        if [[ "${keepalive}" =~ ^[0-9]+$ ]] && [[ "${keepalive}" -gt 0 ]]; then
            printf 'PersistentKeepalive = %s\n' "${keepalive}"
        fi
    } > "${tmp_conf}"

    if ! sec_validate_wg_conf_syntax "${tmp_conf}"; then
        ui_error "La configuración generada no pasó la validación de sintaxis. Abortando."
        sec_secure_delete_file "${tmp_conf}" 0
        return 1
    fi

    sec_install_conf_file "${tmp_conf}" "${conf_path}"
    sec_secure_delete_file "${tmp_conf}" 0
    logs_record_tunnel "${name}" "INFO" "Perfil '${name}' creado correctamente."
    ui_ok "Perfil '${name}' creado en ${conf_path} (permisos 600)."

    if [[ -n "${public_key}" ]]; then
        printf '\n%s╭─ Clave pública de este cliente (cópiala en tu servidor) ─────╮%s\n' "${C_GREEN}" "${C_RESET}"
        printf '  %s%s%s\n' "${C_BOLD}" "${public_key}" "${C_RESET}"
        printf '%s╰──────────────────────────────────────────────────────────────╯%s\n' "${C_GREEN}" "${C_RESET}"
    fi

    if ui_confirm "¿Deseas activar el túnel '${name}' ahora?" "n"; then
        wg_cmd_up "${name}"
    fi
    return 0
}

# Modificar un perfil existente usando $EDITOR con respaldo previo, validación y reinicio opcional
profiles_cmd_edit() {
    local iface="${1:-}"
    if [[ -z "${iface}" ]]; then
        local sel_rc=0
        iface="$(wg_select_profile "Selecciona el perfil a MODIFICAR" "all")" || sel_rc=$?
        if [[ "${sel_rc}" -eq "${WGADMIN_EXIT_APP_CODE}" ]]; then
            return "${WGADMIN_EXIT_APP_CODE}"
        fi
        [[ "${sel_rc}" -ne 0 ]] && return 1
    fi

    local conf_path
    conf_path="$(sec_profile_path "${iface}")" || return 1
    if ! wg_profile_exists "${iface}"; then
        ui_error "El perfil '${iface}' no existe."
        return 1
    fi

    local editor="${EDITOR:-}"
    if [[ -z "${editor}" ]]; then
        if command -v nano >/dev/null 2>&1; then
            editor="nano"
        elif command -v vi >/dev/null 2>&1; then
            editor="vi"
        else
            ui_error "No se encontró un editor (define \$EDITOR o instala nano/vi)."
            return 1
        fi
    fi

    local tmp_orig tmp_edit
    tmp_orig="$(sec_mktemp_file "wg_orig_${iface}")"
    tmp_edit="$(sec_mktemp_file "wg_edit_${iface}")"
    sec_read_conf_file "${conf_path}" > "${tmp_orig}"
    cp -- "${tmp_orig}" "${tmp_edit}"
    chmod 600 -- "${tmp_edit}"

    while true; do
        "${editor}" "${tmp_edit}"

        if cmp -s "${tmp_orig}" "${tmp_edit}"; then
            ui_info "No se detectaron cambios en '${iface}'."
            sec_secure_delete_file "${tmp_orig}" 0
            sec_secure_delete_file "${tmp_edit}" 0
            return 0
        fi

        if sec_validate_wg_conf_syntax "${tmp_edit}"; then
            break
        fi

        ui_warn "El archivo modificado contiene errores de sintaxis. El perfil original NO fue alterado."
        if ! ui_confirm "¿Deseas volver a abrir el editor para corregir?" "y"; then
            ui_info "Cambios descartados. El perfil '${iface}' permanece intacto."
            sec_secure_delete_file "${tmp_orig}" 0
            sec_secure_delete_file "${tmp_edit}" 0
            return 1
        fi
    done

    local bak_file
    bak_file="$(profiles_backup_conf "${iface}")"
    sec_install_conf_file "${tmp_edit}" "${conf_path}"
    sec_secure_delete_file "${tmp_orig}" 0
    sec_secure_delete_file "${tmp_edit}" 0

    logs_record_tunnel "${iface}" "INFO" "Perfil '${iface}' modificado correctamente (respaldo en ${bak_file})."
    ui_ok "Perfil '${iface}' actualizado correctamente."
    ui_info "Respaldo previo guardado en: ${bak_file}"

    if wg_is_active "${iface}"; then
        if ui_confirm "El túnel '${iface}' está activo. ¿Reiniciarlo ahora para aplicar los cambios?" "y"; then
            wg_cmd_down "${iface}" "1" && wg_cmd_up "${iface}" "keep"
        fi
    fi
    return 0
}

# Eliminar un perfil con confirmación explícita (S=Si / N=No), desactivación previa y respaldo opcional
profiles_cmd_delete() {
    local iface="${1:-}"
    local auto_yes="${2:-0}"

    if [[ -z "${iface}" ]]; then
        local sel_rc=0
        iface="$(wg_select_profile "Selecciona el perfil a ELIMINAR" "all")" || sel_rc=$?
        if [[ "${sel_rc}" -eq "${WGADMIN_EXIT_APP_CODE}" ]]; then
            return "${WGADMIN_EXIT_APP_CODE}"
        fi
        [[ "${sel_rc}" -ne 0 ]] && return 1
    fi

    local conf_path
    conf_path="$(sec_profile_path "${iface}")" || return 1
    if ! wg_profile_exists "${iface}"; then
        ui_error "El perfil '${iface}' no existe."
        return 1
    fi

    if [[ "${auto_yes}" != "1" ]]; then
        ui_warn "Vas a eliminar permanentemente el perfil '${iface}' (${conf_path})."
        if ! ui_confirm "¿Confirmas ELIMINAR el perfil '${iface}'?" "n"; then
            ui_info "Eliminación cancelada."
            return 0
        fi

        if ui_confirm "¿Guardar una copia de respaldo en ${WGADMIN_BACKUP_DIR} antes de eliminar?" "y"; then
            local bak_file
            bak_file="$(profiles_backup_conf "${iface}")"
            ui_ok "Respaldo guardado en: ${bak_file}"
        fi
    fi

    if wg_is_active "${iface}"; then
        ui_info "El túnel '${iface}' está activo; desactivando antes de eliminar..."
        wg_cmd_down "${iface}" "1" || {
            ui_error "No se pudo desactivar '${iface}'. Abortando eliminación por seguridad."
            return 1
        }
    fi

    sec_secure_delete_file "${conf_path}" 1
    logs_record_tunnel "${iface}" "WARN" "Perfil '${iface}' eliminado."
    ui_ok "Perfil '${iface}' eliminado de forma segura."
    return 0
}
