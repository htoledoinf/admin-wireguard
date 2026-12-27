# shellcheck shell=bash
# Navegador interactivo de directorios y archivos en Bash puro (paginado 1..9, 1 sola tecla sin Enter).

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

    while IFS= read -r entry; do
        [[ -z "${entry}" ]] && continue
        base="$(basename -- "${entry}")"
        if [[ "${show_hidden}" != "1" && "${base}" == .* ]]; then
            continue
        fi
        dirs+=("${base}")
    done < <(find "${dir}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)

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

# Navegador interactivo para seleccionar un DIRECTORIO (usado en Exportar — 1 sola tecla sin Enter)
browser_select_directory() {
    local start_dir="${1:-${HOME}}"
    local title="${2:-Seleccionar directorio destino}"
    local current_dir show_hidden=0 page=0 page_size=8
    local -a subdirs=()
    local item choice idx target new_dir manual_dir total total_pages start end key_num

    if [[ ! -d "${start_dir}" ]]; then
        mkdir -p -- "${start_dir}" 2>/dev/null || start_dir="${HOME}"
    fi
    current_dir="$(browser_resolve_dir "${start_dir}")"

    while true; do
        subdirs=()
        while IFS= read -r item; do
            [[ -z "${item}" ]] && continue
            subdirs+=("${item}")
        done < <(browser_list_subdirs "${current_dir}" "${show_hidden}")

        total="${#subdirs[@]}"
        total_pages=$(( (total + page_size - 1) / page_size ))
        (( total_pages == 0 )) && total_pages=1
        (( page >= total_pages )) && page=$(( total_pages - 1 ))
        (( page < 0 )) && page=0

        start=$(( page * page_size ))
        end=$(( start + page_size ))
        (( end > total )) && end="${total}"

        ui_clear >&2
        if [[ "${total_pages}" -gt 1 ]]; then
            printf '%s▸ %s  %s(Página %d/%d)%s\n' \
                "${C_BOLD}${C_CYAN}" "${title}" "${C_DIM}" $(( page + 1 )) "${total_pages}" "${C_RESET}" >&2
        else
            printf '%s▸ %s%s\n' "${C_BOLD}${C_CYAN}" "${title}" "${C_RESET}" >&2
        fi
        ui_hr >&2
        printf '  %s📂 Ruta actual:%s %s%s%s\n' "${C_BOLD}" "${C_RESET}" "${C_GREEN}" "${current_dir}" "${C_RESET}" >&2
        ui_hr >&2

        printf '  %s1)%s 📁 .. %s(subir al directorio padre)%s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2
        key_num=2
        for (( idx = start; idx < end; idx++ )); do
            printf '  %s%d)%s 📁 %s/\n' "${C_CYAN}${C_BOLD}" "${key_num}" "${C_RESET}" "${subdirs[${idx}]}" >&2
            key_num=$(( key_num + 1 ))
        done

        if [[ "${total}" -eq 0 ]]; then
            printf '  %s(sin subdirectorios visibles aquí)%s\n' "${C_DIM}" "${C_RESET}" >&2
        fi

        printf '\n' >&2
        ui_hr >&2
        if [[ "${total_pages}" -gt 1 ]]; then
            printf '  %s[<]%s Página anterior   %s[>]%s Página siguiente\n' "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" >&2
        fi
        printf '  %s[s]%s Seleccionar este directorio   %s[n]%s Nueva carpeta   %s[r]%s Escribir ruta\n' \
            "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" >&2
        local hidden_label="OFF"
        [[ "${show_hidden}" == "1" ]] && hidden_label="ON"
        printf '  %s[h]%s Home (~)   %s[b]%s Backups   %s[.]%s Ocultos (%s)   %s[0]%s Volver   %s[x]%s Salir\n' \
            "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" \
            "${hidden_label}" "${C_DIM}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2

        choice="$(ui_read_key)" || return 1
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
                page=0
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
            h|H)
                current_dir="$(browser_resolve_dir "${HOME}")"
                page=0
                ;;
            b|B)
                mkdir -p -- "${WGADMIN_BACKUP_DIR}" 2>/dev/null || true
                current_dir="$(browser_resolve_dir "${WGADMIN_BACKUP_DIR}")"
                page=0
                ;;
            ".")
                if [[ "${show_hidden}" == "1" ]]; then
                    show_hidden=0
                else
                    show_hidden=1
                fi
                page=0
                ;;
            n|N)
                printf '\n' >&2
                new_dir="$(ui_prompt "Nombre de la nueva carpeta")"
                if [[ -z "${new_dir}" || "${new_dir}" == *"/"* || "${new_dir}" == *".."* ]]; then
                    ui_warn "Nombre de carpeta inválido." >&2
                    ui_pause >&2
                else
                    if mkdir -p -- "${current_dir}/${new_dir}" 2>/dev/null; then
                        current_dir="$(browser_resolve_dir "${current_dir}/${new_dir}")"
                        page=0
                    else
                        ui_error "No se pudo crear la carpeta '${new_dir}'."
                        ui_pause >&2
                    fi
                fi
                ;;
            r|R)
                printf '\n' >&2
                manual_dir="$(ui_prompt "Escribe la ruta del directorio" "${current_dir}")"
                manual_dir="${manual_dir/#\~/${HOME}}"
                if ! sec_validate_path "${manual_dir}"; then
                    ui_error "Ruta inválida."
                    ui_pause >&2
                elif [[ -d "${manual_dir}" ]]; then
                    current_dir="$(browser_resolve_dir "${manual_dir}")"
                    page=0
                else
                    if ui_confirm "El directorio '${manual_dir}' no existe. ¿Crearlo?" "y"; then
                        if mkdir -p -- "${manual_dir}" 2>/dev/null; then
                            current_dir="$(browser_resolve_dir "${manual_dir}")"
                            page=0
                        else
                            ui_error "No se pudo crear '${manual_dir}'."
                            ui_pause >&2
                        fi
                    fi
                fi
                ;;
            [2-9])
                local dir_idx=$(( start + choice - 2 ))
                if (( dir_idx >= start && dir_idx < end )); then
                    target="${current_dir}/${subdirs[${dir_idx}]}"
                    if [[ -r "${target}" && -x "${target}" ]]; then
                        current_dir="$(browser_resolve_dir "${target}")"
                        page=0
                    else
                        ui_error "Sin permisos para abrir '${target}'."
                        ui_pause >&2
                    fi
                fi
                ;;
            "")
                [[ ! -t 0 ]] && return 1
                ;;
        esac
    done
}

# Navegador interactivo para seleccionar un ARCHIVO (usado en Importar — 1 sola tecla sin Enter)
browser_select_file() {
    local start_dir="${1:-${HOME}}"
    local title="${2:-Seleccionar archivo a importar (.conf / .tar.gz / .enc)}"
    local current_dir show_hidden=0 only_wg=1 page=0 page_size=8
    local -a entry_types=()
    local -a entry_names=()
    local item choice idx key_num total total_pages start end target manual_path

    if [[ ! -d "${start_dir}" ]]; then
        start_dir="${HOME}"
    fi
    current_dir="$(browser_resolve_dir "${start_dir}")"

    while true; do
        entry_types=()
        entry_names=()
        local file_count=0

        while IFS= read -r item; do
            [[ -z "${item}" ]] && continue
            entry_types+=("dir")
            entry_names+=("${item}")
        done < <(browser_list_subdirs "${current_dir}" "${show_hidden}")

        while IFS= read -r item; do
            [[ -z "${item}" ]] && continue
            entry_types+=("file")
            entry_names+=("${item}")
            file_count=$(( file_count + 1 ))
        done < <(browser_list_files "${current_dir}" "${show_hidden}" "${only_wg}")

        total="${#entry_names[@]}"
        total_pages=$(( (total + page_size - 1) / page_size ))
        (( total_pages == 0 )) && total_pages=1
        (( page >= total_pages )) && page=$(( total_pages - 1 ))
        (( page < 0 )) && page=0

        start=$(( page * page_size ))
        end=$(( start + page_size ))
        (( end > total )) && end="${total}"

        ui_clear >&2
        if [[ "${total_pages}" -gt 1 ]]; then
            printf '%s▸ %s  %s(Página %d/%d)%s\n' \
                "${C_BOLD}${C_CYAN}" "${title}" "${C_DIM}" $(( page + 1 )) "${total_pages}" "${C_RESET}" >&2
        else
            printf '%s▸ %s%s\n' "${C_BOLD}${C_CYAN}" "${title}" "${C_RESET}" >&2
        fi
        ui_hr >&2
        local filter_label="todos los archivos"
        [[ "${only_wg}" == "1" ]] && filter_label="solo .conf/.tar.gz/.enc"
        printf '  %s📂 Ruta actual:%s %s%s%s   %s(Filtro: %s)%s\n' \
            "${C_BOLD}" "${C_RESET}" "${C_GREEN}" "${current_dir}" "${C_RESET}" \
            "${C_DIM}" "${filter_label}" "${C_RESET}" >&2
        ui_hr >&2

        printf '  %s1)%s 📁 .. %s(subir al directorio padre)%s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2
        key_num=2
        for (( idx = start; idx < end; idx++ )); do
            item="${entry_names[${idx}]}"
            if [[ "${entry_types[${idx}]}" == "dir" ]]; then
                printf '  %s%d)%s 📁 %s/\n' "${C_CYAN}${C_BOLD}" "${key_num}" "${C_RESET}" "${item}" >&2
            elif [[ "${item}" == *.enc ]]; then
                printf '  %s%d)%s 🔒 %s%s%s\n' "${C_GREEN}${C_BOLD}" "${key_num}" "${C_RESET}" "${C_YELLOW}" "${item}" "${C_RESET}" >&2
            else
                printf '  %s%d)%s 📄 %s%s%s\n' "${C_GREEN}${C_BOLD}" "${key_num}" "${C_RESET}" "${C_GREEN}" "${item}" "${C_RESET}" >&2
            fi
            key_num=$(( key_num + 1 ))
        done

        if [[ "${file_count}" -eq 0 ]]; then
            printf '  %s(no hay archivos importables aquí; navega o pulsa [a] para ver todos)%s\n' \
                "${C_DIM}" "${C_RESET}" >&2
        fi

        printf '\n' >&2
        ui_hr >&2
        if [[ "${total_pages}" -gt 1 ]]; then
            printf '  %s[<]%s Página anterior   %s[>]%s Página siguiente\n' "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" >&2
        fi
        local hidden_label="OFF"
        [[ "${show_hidden}" == "1" ]] && hidden_label="ON"
        printf '  %s[h]%s Home (~)   %s[b]%s Backups   %s[a]%s Ver todos/solo WG   %s[.]%s Ocultos (%s)\n' \
            "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" "${C_CYAN}" "${C_RESET}" \
            "${C_CYAN}" "${C_RESET}" "${hidden_label}" >&2
        printf '  %s[r]%s Escribir ruta manual   %s[0]%s Volver   %s[x]%s Salir\n' \
            "${C_CYAN}" "${C_RESET}" "${C_DIM}" "${C_RESET}" "${C_DIM}" "${C_RESET}" >&2

        choice="$(ui_read_key)" || return 1
        case "${choice}" in
            x|X)
                return "${WGADMIN_EXIT_APP_CODE}"
                ;;
            0|q|Q)
                return 1
                ;;
            1|"..")
                current_dir="$(browser_resolve_dir "${current_dir}/..")"
                page=0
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
            h|H)
                current_dir="$(browser_resolve_dir "${HOME}")"
                page=0
                ;;
            b|B)
                mkdir -p -- "${WGADMIN_BACKUP_DIR}" 2>/dev/null || true
                current_dir="$(browser_resolve_dir "${WGADMIN_BACKUP_DIR}")"
                page=0
                ;;
            a|A)
                if [[ "${only_wg}" == "1" ]]; then
                    only_wg=0
                else
                    only_wg=1
                fi
                page=0
                ;;
            ".")
                if [[ "${show_hidden}" == "1" ]]; then
                    show_hidden=0
                else
                    show_hidden=1
                fi
                page=0
                ;;
            r|R)
                printf '\n' >&2
                manual_path="$(ui_prompt "Ruta completa del archivo a importar")"
                manual_path="${manual_path/#\~/${HOME}}"
                if sec_validate_path "${manual_path}" && [[ -f "${manual_path}" ]]; then
                    printf '%s' "${manual_path}"
                    return 0
                fi
                ui_error "Archivo no encontrado: '${manual_path}'."
                ui_pause >&2
                ;;
            [2-9])
                local pick=$(( start + choice - 2 ))
                if (( pick >= start && pick < end )); then
                    if [[ "${entry_types[${pick}]}" == "dir" ]]; then
                        target="${current_dir}/${entry_names[${pick}]}"
                        if [[ -r "${target}" && -x "${target}" ]]; then
                            current_dir="$(browser_resolve_dir "${target}")"
                            page=0
                        else
                            ui_error "Sin permisos para abrir '${target}'."
                            ui_pause >&2
                        fi
                    else
                        printf '%s/%s' "${current_dir}" "${entry_names[${pick}]}"
                        return 0
                    fi
                fi
                ;;
            "")
                [[ ! -t 0 ]] && return 1
                ;;
        esac
    done
}
