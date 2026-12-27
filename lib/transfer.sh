# shellcheck shell=bash
# Exportación e importación de perfiles (.conf individual o .tar.gz completo)
# con cifrado opcional AES-256-CBC + PBKDF2 vía OpenSSL y protección anti-zip-slip.

# Solicita contraseña de cifrado (o usa WGADMIN_PASSPHRASE si se definió en entorno)
transfer_get_passphrase() {
    local confirm_mode="${1:-0}"
    if [[ -n "${WGADMIN_PASSPHRASE:-}" ]]; then
        printf '%s' "${WGADMIN_PASSPHRASE}"
        return 0
    fi
    local pass1 pass2
    pass1="$(ui_prompt_secret "Contraseña de cifrado")"
    if [[ -z "${pass1}" ]]; then
        ui_error "La contraseña no puede estar vacía."
        return 1
    fi
    if [[ "${confirm_mode}" == "1" ]]; then
        pass2="$(ui_prompt_secret "Confirmar contraseña")"
        if [[ "${pass1}" != "${pass2}" ]]; then
            ui_error "Las contraseñas no coinciden."
            return 1
        fi
    fi
    printf '%s' "${pass1}"
}

# Cifra un archivo de entrada a uno de salida usando archivo temporal para la clave (nunca en argv)
transfer_encrypt_file() {
    local src="$1"
    local dst="$2"
    local passphrase="$3"
    local pass_file
    pass_file="$(sec_mktemp_file "wg_pass")"
    printf '%s' "${passphrase}" > "${pass_file}"
    chmod 600 -- "${pass_file}"

    local rc=0
    ( umask 077 && "${OPENSSL_BIN}" enc -aes-256-cbc -pbkdf2 -iter 100000 -salt \
        -in "${src}" -out "${dst}" -pass "file:${pass_file}" 2>/dev/null ) || rc=$?
    sec_secure_delete_file "${pass_file}" 0
    if [[ "${rc}" -eq 0 ]]; then
        chmod 600 -- "${dst}"
    fi
    return "${rc}"
}

# Descifra un archivo cifrado con AES-256-CBC + PBKDF2
transfer_decrypt_file() {
    local src="$1"
    local dst="$2"
    local passphrase="$3"
    local pass_file
    pass_file="$(sec_mktemp_file "wg_pass")"
    printf '%s' "${passphrase}" > "${pass_file}"
    chmod 600 -- "${pass_file}"

    local rc=0
    ( umask 077 && "${OPENSSL_BIN}" enc -d -aes-256-cbc -pbkdf2 -iter 100000 \
        -in "${src}" -out "${dst}" -pass "file:${pass_file}" 2>/dev/null ) || rc=$?
    sec_secure_delete_file "${pass_file}" 0
    if [[ "${rc}" -eq 0 ]]; then
        chmod 600 -- "${dst}"
    fi
    return "${rc}"
}

# Detecta si un archivo parece estar cifrado con OpenSSL (cabecera Salted__ o extensión .enc)
transfer_is_encrypted_file() {
    local filepath="$1"
    if [[ "${filepath}" == *.enc ]]; then
        return 0
    fi
    local header
    header="$(head -c 8 -- "${filepath}" 2>/dev/null || true)"
    [[ "${header}" == "Salted__" ]]
}

# Valida que un archivo tar.gz no contenga path traversal (Zip-Slip), rutas absolutas ni archivos no .conf
transfer_validate_tar_entries() {
    local tar_file="$1"
    local entries entry base_name
    entries="$(tar -tzf "${tar_file}" 2>/dev/null)" || {
        ui_error "Archivo tar.gz inválido o corrupto."
        return 1
    }
    if [[ -z "${entries}" ]]; then
        ui_error "El paquete tar.gz está vacío."
        return 1
    fi

    while IFS= read -r entry; do
        [[ -z "${entry}" ]] && continue
        # Rechazar rutas absolutas, traversal o subdirectorios inesperados
        if [[ "${entry}" == /* ]] || [[ "${entry}" == *".."* ]] || [[ "${entry}" == *"/"* ]]; then
            ui_error "Entrada insegura detectada en el archivo tar.gz: '${entry}'."
            return 1
        fi
        if [[ "${entry}" != *.conf ]]; then
            ui_error "El paquete contiene un archivo no permitido (solo *.conf): '${entry}'."
            return 1
        fi
        base_name="${entry%.conf}"
        if ! sec_validate_profile_name "${base_name}"; then
            ui_error "Nombre de perfil inválido dentro del paquete: '${entry}'."
            return 1
        fi
    done <<< "${entries}"
    return 0
}

# Comando: exportar perfil individual (.conf) o todos los perfiles (.tar.gz), plano o cifrado
transfer_cmd_export() {
    local mode="${1:-}"        # single | all | ""
    local profile="${2:-}"
    local dest_path="${3:-}"
    local encrypt_flag="${4:-}" # 1 | 0 | ""

    ui_section "Exportar perfil(es) WireGuard"

    if [[ -z "${mode}" ]]; then
        printf '  %s1)%s Exportar un perfil individual (.conf)\n' "${C_CYAN}" "${C_RESET}"
        printf '  %s2)%s Exportar backup completo de todos los perfiles (.tar.gz)\n' "${C_CYAN}" "${C_RESET}"
        printf '  %s0)%s Volver    %sx)%s Salir\n' "${C_DIM}" "${C_RESET}" "${C_DIM}" "${C_RESET}"
        local choice
        choice="$(ui_read_key)" || return 0
        case "${choice}" in
            1) mode="single" ;;
            2) mode="all" ;;
            x|X) return "${WGADMIN_EXIT_APP_CODE}" ;;
            *) ui_info "Exportación cancelada."; return 0 ;;
        esac
    fi

    if [[ -z "${encrypt_flag}" ]]; then
        if ui_confirm "¿Cifrar el archivo exportado con contraseña (AES-256 recomendado)?" "y"; then
            encrypt_flag="1"
        else
            encrypt_flag="0"
        fi
    fi

    local payload_file default_name
    if [[ "${mode}" == "single" ]]; then
        if [[ -z "${profile}" ]]; then
            local sel_rc=0
            profile="$(wg_select_profile "Selecciona el perfil a EXPORTAR" "all")" || sel_rc=$?
            if [[ "${sel_rc}" -eq "${WGADMIN_EXIT_APP_CODE}" ]]; then
                return "${WGADMIN_EXIT_APP_CODE}"
            fi
            [[ "${sel_rc}" -ne 0 ]] && return 1
        fi
        local conf_path
        conf_path="$(sec_profile_path "${profile}")" || return 1
        if ! wg_profile_exists "${profile}"; then
            ui_error "El perfil '${profile}' no existe."
            return 1
        fi
        payload_file="$(sec_mktemp_file "wg_export_${profile}")"
        sec_read_conf_file "${conf_path}" > "${payload_file}"
        chmod 600 -- "${payload_file}"
        default_name="${profile}.conf"
    elif [[ "${mode}" == "all" ]]; then
        local profiles
        profiles="$(wg_list_profiles)"
        if [[ -z "${profiles}" ]]; then
            ui_warn "No hay perfiles disponibles para exportar."
            return 1
        fi
        local stage_dir name cpath
        stage_dir="$(sec_mktemp_dir "wg_export_all")"
        while IFS= read -r name; do
            [[ -z "${name}" ]] && continue
            cpath="$(sec_profile_path "${name}")"
            ( umask 077 && sec_read_conf_file "${cpath}" > "${stage_dir}/${name}.conf" )
        done <<< "${profiles}"

        payload_file="$(sec_mktemp_file "wg_export_bundle")"
        local -a conf_names=()
        while IFS= read -r name; do
            [[ -z "${name}" ]] && continue
            conf_names+=("${name}.conf")
        done <<< "${profiles}"
        ( umask 077 && tar -czf "${payload_file}" -C "${stage_dir}" "${conf_names[@]}" )
        chmod 600 -- "${payload_file}"
        default_name="wireguard_backup_$(date '+%Y%m%d_%H%M%S').tar.gz"
    else
        ui_error "Modo de exportación inválido: '${mode}'."
        return 1
    fi

    if [[ "${encrypt_flag}" == "1" ]]; then
        default_name="${default_name}.enc"
    fi

    if [[ -z "${dest_path}" ]]; then
        mkdir -p -- "${WGADMIN_BACKUP_DIR}"
        local chosen_dir chosen_name br_rc=0
        chosen_dir="$(browser_select_directory "${WGADMIN_BACKUP_DIR}" "Exportar — Selecciona el directorio destino")" || br_rc=$?
        if [[ "${br_rc}" -eq "${WGADMIN_EXIT_APP_CODE}" ]]; then
            sec_secure_delete_file "${payload_file}" 0
            return "${WGADMIN_EXIT_APP_CODE}"
        fi
        if [[ "${br_rc}" -ne 0 ]]; then
            ui_info "Exportación cancelada."
            sec_secure_delete_file "${payload_file}" 0
            return 0
        fi
        chosen_name="$(ui_prompt "Nombre del archivo en ${chosen_dir}" "${default_name}")"
        if [[ -z "${chosen_name}" || "${chosen_name}" == *"/"* || "${chosen_name}" == *".."* ]]; then
            ui_error "Nombre de archivo inválido: '${chosen_name}'."
            sec_secure_delete_file "${payload_file}" 0
            return 1
        fi
        dest_path="${chosen_dir}/${chosen_name}"
    fi
    if ! sec_validate_path "${dest_path}"; then
        ui_error "Ruta de destino inválida."
        sec_secure_delete_file "${payload_file}" 0
        return 1
    fi

    local dest_dir
    dest_dir="$(dirname -- "${dest_path}")"
    mkdir -p -- "${dest_dir}"

    if [[ "${encrypt_flag}" == "1" ]]; then
        local passphrase
        passphrase="$(transfer_get_passphrase 1)" || {
            sec_secure_delete_file "${payload_file}" 0
            return 1
        }
        if ! transfer_encrypt_file "${payload_file}" "${dest_path}" "${passphrase}"; then
            ui_error "Error al cifrar el archivo con OpenSSL."
            sec_secure_delete_file "${payload_file}" 0
            return 1
        fi
        ui_ok "Exportación cifrada completada: ${dest_path} (permisos 600)."
    else
        ( umask 077 && cp -- "${payload_file}" "${dest_path}" )
        chmod 600 -- "${dest_path}"
        ui_warn "Archivo exportado SIN cifrar (contiene PrivateKey). Protégelo adecuadamente."
        ui_ok "Exportación completada: ${dest_path} (permisos 600)."
    fi

    sec_secure_delete_file "${payload_file}" 0
    return 0
}

# Instala un único archivo .conf validado, protegiendo contra sobrescritura accidental
transfer_install_single_conf() {
    local src_conf="$1"
    local profile_name="$2"
    local force_overwrite="${3:-0}"

    if ! sec_validate_profile_name "${profile_name}"; then
        ui_error "Nombre de perfil destino inválido: '${profile_name}'."
        return 1
    fi
    if ! sec_validate_wg_conf_syntax "${src_conf}"; then
        ui_error "El archivo importado para '${profile_name}' falló la validación de sintaxis."
        return 1
    fi

    local dest_conf
    dest_conf="$(sec_profile_path "${profile_name}")" || return 1
    if wg_profile_exists "${profile_name}" && [[ "${force_overwrite}" != "1" ]]; then
        if ! ui_confirm "El perfil '${profile_name}' ya existe. ¿Sobrescribirlo?" "n"; then
            ui_info "Omitido perfil existente '${profile_name}'."
            return 0
        fi
        local bak_file
        bak_file="$(profiles_backup_conf "${profile_name}")"
        ui_info "Respaldo del perfil previo guardado en: ${bak_file}"
    fi

    sec_install_conf_file "${src_conf}" "${dest_conf}"
    logs_record_tunnel "${profile_name}" "INFO" "Perfil '${profile_name}' importado correctamente."
    ui_ok "Perfil '${profile_name}' importado en ${dest_conf} (permisos 600)."
    return 0
}

# Comando: importar perfil individual (.conf / .conf.enc) o backup (.tar.gz / .tar.gz.enc)
transfer_cmd_import() {
    local src_path="${1:-}"
    local target_name="${2:-}"
    local force_overwrite="${3:-0}"

    ui_section "Importar perfil(es) WireGuard"

    if [[ -z "${src_path}" ]]; then
        local start_browse="${WGADMIN_BACKUP_DIR}" br_rc=0
        [[ -d "${start_browse}" ]] || start_browse="${HOME}"
        src_path="$(browser_select_file "${start_browse}" "Importar — Selecciona el archivo (.conf / .tar.gz / .enc)")" || br_rc=$?
        if [[ "${br_rc}" -eq "${WGADMIN_EXIT_APP_CODE}" ]]; then
            return "${WGADMIN_EXIT_APP_CODE}"
        fi
        if [[ "${br_rc}" -ne 0 ]]; then
            ui_info "Importación cancelada."
            return 0
        fi
    fi
    if ! sec_validate_path "${src_path}" || [[ ! -f "${src_path}" ]]; then
        ui_error "El archivo no existe: '${src_path}'."
        return 1
    fi

    local work_file="${src_path}"
    local logical_name
    logical_name="$(basename -- "${src_path}")"
    local decrypted_tmp=""

    if transfer_is_encrypted_file "${src_path}"; then
        ui_info "Archivo cifrado detectado. Descifrando..."
        local passphrase
        passphrase="$(transfer_get_passphrase 0)" || return 1
        decrypted_tmp="$(sec_mktemp_file "wg_import_dec")"
        if ! transfer_decrypt_file "${src_path}" "${decrypted_tmp}" "${passphrase}"; then
            ui_error "No se pudo descifrar el archivo (contraseña incorrecta o archivo corrupto)."
            sec_secure_delete_file "${decrypted_tmp}" 0
            return 1
        fi
        work_file="${decrypted_tmp}"
        logical_name="${logical_name%.enc}"
    fi

    local rc=0
    if [[ "${logical_name}" == *.tar.gz ]] || [[ "${logical_name}" == *.tgz ]]; then
        if ! transfer_validate_tar_entries "${work_file}"; then
            [[ -n "${decrypted_tmp}" ]] && sec_secure_delete_file "${decrypted_tmp}" 0
            return 1
        fi
        local extract_dir
        extract_dir="$(sec_mktemp_dir "wg_import_tar")"
        tar -xzf "${work_file}" -C "${extract_dir}" --no-same-owner --no-same-permissions 2>/dev/null || {
            ui_error "Error al extraer el paquete tar.gz."
            [[ -n "${decrypted_tmp}" ]] && sec_secure_delete_file "${decrypted_tmp}" 0
            return 1
        }

        local f base pname
        for f in "${extract_dir}"/*.conf; do
            [[ -f "${f}" ]] || continue
            base="$(basename -- "${f}")"
            pname="${base%.conf}"
            transfer_install_single_conf "${f}" "${pname}" "${force_overwrite}" || rc=1
        done
    else
        local suggested="${target_name}"
        if [[ -z "${suggested}" ]]; then
            suggested="${logical_name%.conf}"
            if [[ -t 0 ]]; then
                suggested="$(ui_prompt "Nombre para el perfil importado" "${suggested}")"
            fi
        fi
        transfer_install_single_conf "${work_file}" "${suggested}" "${force_overwrite}" || rc=$?
    fi

    [[ -n "${decrypted_tmp}" ]] && sec_secure_delete_file "${decrypted_tmp}" 0
    return "${rc}"
}
