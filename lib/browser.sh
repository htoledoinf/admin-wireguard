# shellcheck shell=bash
# Navegador interactivo de directorios y archivos en Bash puro (cero dependencias externas).

# Verifica si un archivo coincide con formatos importables de WireGuard
browser_is_wg_artifact() {
    local fname="$1"
    case "${fname}" in
        *.conf|*.conf.enc|*.tar.gz|*.tar.gz.enc|*.tgz|*.tgz.enc|*.enc)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# Normaliza una ruta existente (resuelve .. y rutas relativas)
browser_resolve_dir() {
    local dir="${1:-}"
    if [[ -n "${dir}" && -d "${dir}" ]]; then
        ( cd -- "${dir}" 2>/dev/null && pwd -P ) && return 0
    fi
    pwd -P
}

# Lista subdirectorios de un directorio (ordenados alfabéticamente)
browser_list_subdirs() {
    local dir="$1"
    local show_hidden="${2:-0}"
    local entry base
    local -a dirs=()

    if [[ "${show_hidden}" == "1" ]]; then
        while IFS= read -r entry; do
            [[ -z "${entry}" ]] && continue
            base="$(basename -- "${entry}")"
            dirs+=("${base}")
        done < <(find "${dir}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)
    else
        while IFS= read -r entry; do
            [[ -z "${entry}" ]] && continue
            base="$(basename -- "${entry}")"
            [[ "${base}" == .* ]] && continue
            dirs+=("${base}")
        done < <(find "${dir}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)
    fi

    if [[ "${#dirs[@]}" -gt 0 ]]; then
        printf '%s\n' "${dirs[@]}"
    fi
}

# Lista archivos regulares de un directorio (opcionalmente filtrados por formatos WireGuard)
browser_list_files() {
    local dir="$1"
    local show_hidden="${2:-0}"
    local only_wg="${3:-1}"
    local entry base
    local -a files=()

    while IFS= read -r entry; do
        [[ -z "${entry}" ]] && continue
        base="$(basename -- "${entry}")"
        if [[ "${show_hidden}" != "1" && "${base}" == .* ]]; then
            continue
        fi
        if [[ "${only_wg}" == "1" ]] && ! browser_is_wg_artifact "${base}"; then
            continue
        fi
        files+=("${base}")
    done < <(find "${dir}" -mindepth 1 -maxdepth 1 -type f 2>/dev/null | sort)

    if [[ "${#files[@]}" -gt 0 ]]; then
        printf '%s\n' "${files[@]}"
    fi
}

# Navegador interactivo para seleccionar un DIRECTORIO (usado en Exportar)
browser_select_directory() {
    local start_dir="${1:-${HOME}}"
    local title="${2:-Seleccionar directorio destino}"
    local current_dir show_hidden=0
    local -a subdirs=()
    local item choice idx target new_dir manual_dir

    if [[ ! -d "${start_dir}" ]]; then
        mkdir -p -- "${start_dir}" 2>/dev/null || start_dir="${HOME}"
    fi
    current_dir="$(browser_resolve_dir "${start_dir}")"

    while true; do
        ui_clear >&2
        printf '%s▸ %s%s\n' "${C_BOLD}${C_CYAN}" "${title}" "${C_RESET}" >&2
        ui_hr >&2
        printf '  %s📂 Ruta actual:%s %s%s%s\n' "${C_BOLD}" "${C_RESET}" "${C_GREEN}" "${current_dir}" "${C_RESET}" >&2
        ui_hr >&2

        subdirs=()
        while IFS= read -r item; do
            [[ -z "${item}" ]] && continue
            subdirs+=("${item}")
        done < <(browser_list_subdirs "${current_dir}" "${show_hidden}")

        printf '  %s 1)%s 📁 .. %s(subir al directorio padre)%s\n' "${C_CYAN}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2
        idx=2
        for item in "${subdirs[@]}"; do
            printf '  %s%2d)%s 📁 %s/\n' "${C_CYAN}" "${idx}" "${C_RESET}" "${item}" >&2
            idx=$(( idx + 1 ))
        done

        if [[ "${#subdirs[@]}" -eq 0 ]]; then
            printf '  %s(sin subdirectorios visibles aquí)%s\n' "${C_DIM}" "${C_RESET}" >&2
        fi

        printf '\n' >&2
        ui_hr >&2
        printf '  %s[s]%s Seleccionar este directorio   %s[n]%s Nueva carpeta   %s[r]%s Escribir ruta\n' \
            "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" >&2
        local hidden_label="OFF"
        [[ "${show_hidden}" == "1" ]] && hidden_label="ON"
        printf '  %s[h]%s Home (~)   %s[b]%s Backups   %s[.]%s Ocultos (%s)   %s[0]%s Volver   %s[x]%s Salir\n' \
            "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" \
            "${hidden_label}" "${C_DIM}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2

        local max_num=$(( 1 + ${#subdirs[@]} ))
        if [[ "${max_num}" -le 9 ]]; then
            choice="$(ui_read_key)" || return 1
        else
            choice="$(ui_prompt "# o acción")"
        fi
        case "${choice}" in
            x|X)
                return "${WGADMIN_EXIT_APP_CODE}"
                ;;
            s|S)
                printf '%s' "${current_dir}"
                return 0
                ;;
            0|q|Q)
                return 1
                ;;
            1|"..")
                current_dir="$(browser_resolve_dir "${current_dir}/..")"
                ;;
            h|H)
                current_dir="$(browser_resolve_dir "${HOME}")"
                ;;
            b|B)
                mkdir -p -- "${WGADMIN_BACKUP_DIR}" 2>/dev/null || true
                current_dir="$(browser_resolve_dir "${WGADMIN_BACKUP_DIR}")"
                ;;
            ".")
                if [[ "${show_hidden}" == "1" ]]; then
                    show_hidden=0
                else
                    show_hidden=1
                fi
                ;;
            n|N)
                new_dir="$(ui_prompt "Nombre de la nueva carpeta")"
                if [[ -z "${new_dir}" || "${new_dir}" == *"/"* || "${new_dir}" == *".."* ]]; then
                    ui_warn "Nombre de carpeta inválido." >&2
                    ui_pause >&2
                else
                    if mkdir -p -- "${current_dir}/${new_dir}" 2>/dev/null; then
                        current_dir="$(browser_resolve_dir "${current_dir}/${new_dir}")"
                    else
                        ui_error "No se pudo crear la carpeta '${new_dir}'."
                        ui_pause >&2
                    fi
                fi
                ;;
            r|R)
                manual_dir="$(ui_prompt "Escribe la ruta del directorio" "${current_dir}")"
                manual_dir="${manual_dir/#\~/${HOME}}"
                if ! sec_validate_path "${manual_dir}"; then
                    ui_error "Ruta inválida."
                    ui_pause >&2
                elif [[ -d "${manual_dir}" ]]; then
                    current_dir="$(browser_resolve_dir "${manual_dir}")"
                else
                    if ui_confirm "El directorio '${manual_dir}' no existe. ¿Crearlo?" "y"; then
                        if mkdir -p -- "${manual_dir}" 2>/dev/null; then
                            current_dir="$(browser_resolve_dir "${manual_dir}")"
                        else
                            ui_error "No se pudo crear '${manual_dir}'."
                            ui_pause >&2
                        fi
                    fi
                fi
                ;;
            "")
                [[ ! -t 0 ]] && return 1
                ;;
            *)
                if [[ "${choice}" =~ ^[0-9]+$ ]]; then
                    local dir_idx=$(( choice - 2 ))
                    if (( dir_idx >= 0 && dir_idx < ${#subdirs[@]} )); then
                        target="${current_dir}/${subdirs[${dir_idx}]}"
                        if [[ -r "${target}" && -x "${target}" ]]; then
                            current_dir="$(browser_resolve_dir "${target}")"
                        else
                            ui_error "Sin permisos para abrir '${target}'."
                            ui_pause >&2
                        fi
                    else
                        ui_warn "Número fuera de rango: '${choice}'." >&2
                        ui_pause >&2
                    fi
                else
                    ui_warn "Opción no reconocida: '${choice}'." >&2
                    ui_pause >&2
                fi
                ;;
        esac
    done
}

# Navegador interactivo para seleccionar un ARCHIVO (usado en Importar)
browser_select_file() {
    local start_dir="${1:-${HOME}}"
    local title="${2:-Seleccionar archivo a importar (.conf / .tar.gz / .enc)}"
    local current_dir show_hidden=0 only_wg=1
    local -a subdirs=()
    local -a files=()
    local item choice idx dir_count total_entries target manual_path

    if [[ ! -d "${start_dir}" ]]; then
        start_dir="${HOME}"
    fi
    current_dir="$(browser_resolve_dir "${start_dir}")"

    while true; do
        ui_clear >&2
        printf '%s▸ %s%s\n' "${C_BOLD}${C_CYAN}" "${title}" "${C_RESET}" >&2
        ui_hr >&2
        local filter_label="todos los archivos"
        [[ "${only_wg}" == "1" ]] && filter_label="solo .conf/.tar.gz/.enc"
        printf '  %s📂 Ruta actual:%s %s%s%s   %s(Filtro: %s)%s\n' \
            "${C_BOLD}" "${C_RESET}" "${C_GREEN}" "${current_dir}" "${C_RESET}" \
            "${C_DIM}" "${filter_label}" "${C_RESET}" >&2
        ui_hr >&2

        subdirs=()
        files=()
        while IFS= read -r item; do
            [[ -z "${item}" ]] && continue
            subdirs+=("${item}")
        done < <(browser_list_subdirs "${current_dir}" "${show_hidden}")

        while IFS= read -r item; do
            [[ -z "${item}" ]] && continue
            files+=("${item}")
        done < <(browser_list_files "${current_dir}" "${show_hidden}" "${only_wg}")

        printf '  %s 1)%s 📁 .. %s(subir al directorio padre)%s\n' "${C_CYAN}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2
        idx=2
        for item in "${subdirs[@]}"; do
            printf '  %s%2d)%s 📁 %s/\n' "${C_CYAN}" "${idx}" "${C_RESET}" "${item}" >&2
            idx=$(( idx + 1 ))
        done

        dir_count="${#subdirs[@]}"
        for item in "${files[@]}"; do
            if [[ "${item}" == *.enc ]]; then
                printf '  %s%2d)%s 🔒 %s%s%s\n' "${C_GREEN}${C_BOLD}" "${idx}" "${C_RESET}" "${C_YELLOW}" "${item}" "${C_RESET}" >&2
            else
                printf '  %s%2d)%s 📄 %s%s%s\n' "${C_GREEN}${C_BOLD}" "${idx}" "${C_RESET}" "${C_GREEN}" "${item}" "${C_RESET}" >&2
            fi
            idx=$(( idx + 1 ))
        done

        if [[ "${#files[@]}" -eq 0 ]]; then
            printf '  %s(no hay archivos importables en este directorio; navega o pulsa [a] para ver todos)%s\n' \
                "${C_DIM}" "${C_RESET}" >&2
        fi

        printf '\n' >&2
        ui_hr >&2
        local hidden_label="OFF"
        [[ "${show_hidden}" == "1" ]] && hidden_label="ON"
        printf '  %s[h]%s Home (~)   %s[b]%s Backups   %s[a]%s Ver todos/solo WG   %s[.]%s Ocultos (%s)\n' \
            "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" \
            "${C_CYAN}" "${C_RESET}" "${hidden_label}" >&2
        printf '  %s[r]%s Escribir ruta manual   %s[0]%s Volver   %s[x]%s Salir\n' \
            "${C_CYAN}" "${C_RESET}" "${C_DIM}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2

        total_entries=$(( 1 + dir_count + ${#files[@]} ))
        if [[ "${total_entries}" -le 9 ]]; then
            choice="$(ui_read_key)" || return 1
        else
            choice="$(ui_prompt "# o acción")"
        fi
        case "${choice}" in
            x|X)
                return "${WGADMIN_EXIT_APP_CODE}"
                ;;
            0|q|Q)
                return 1
                ;;
            1|"..")
                current_dir="$(browser_resolve_dir "${current_dir}/..")"
                ;;
            h|H)
                current_dir="$(browser_resolve_dir "${HOME}")"
                ;;
            b|B)
                mkdir -p -- "${WGADMIN_BACKUP_DIR}" 2>/dev/null || true
                current_dir="$(browser_resolve_dir "${WGADMIN_BACKUP_DIR}")"
                ;;
            a|A)
                if [[ "${only_wg}" == "1" ]]; then
                    only_wg=0
                else
                    only_wg=1
                fi
                ;;
            ".")
                if [[ "${show_hidden}" == "1" ]]; then
                    show_hidden=0
                else
                    show_hidden=1
                fi
                ;;
            r|R)
                manual_path="$(ui_prompt "Ruta completa del archivo a importar")"
                manual_path="${manual_path/#\~/${HOME}}"
                if sec_validate_path "${manual_path}" && [[ -f "${manual_path}" ]]; then
                    printf '%s' "${manual_path}"
                    return 0
                fi
                ui_error "Archivo no encontrado: '${manual_path}'."
                ui_pause >&2
                ;;
            "")
                [[ ! -t 0 ]] && return 1
                ;;
            *)
                total_entries=$(( 1 + dir_count + ${#files[@]} ))
                if [[ "${choice}" =~ ^[0-9]+$ ]] && (( choice >= 2 && choice <= total_entries )); then
                    local offset=$(( choice - 2 ))
                    if (( offset < dir_count )); then
                        target="${current_dir}/${subdirs[${offset}]}"
                        if [[ -r "${target}" && -x "${target}" ]]; then
                            current_dir="$(browser_resolve_dir "${target}")"
                        else
                            ui_error "Sin permisos para abrir '${target}'."
                            ui_pause >&2
                        fi
                    else
                        local file_idx=$(( offset - dir_count ))
                        printf '%s/%s' "${current_dir}" "${files[${file_idx}]}"
                        return 0
                    fi
                else
                    ui_warn "Opción inválida: '${choice}'." >&2
                    ui_pause >&2
                fi
                ;;
        esac
    done
}
