# shellcheck shell=bash
# Utilidades de presentación en terminal (ANSI + Unicode, cero dependencias externas).

ui_init_colors() {
    if [[ -n "${NO_COLOR:-}" ]] || [[ "${WGADMIN_NO_COLOR:-0}" == "1" ]]; then
        C_RESET=""
        C_BOLD=""
        C_DIM=""
        C_RED=""
        C_GREEN=""
        C_YELLOW=""
        C_BLUE=""
        C_CYAN=""
        C_MAGENTA=""
        C_WHITE=""
    else
        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_RED=$'\033[31m'
        C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'
        C_BLUE=$'\033[34m'
        C_CYAN=$'\033[36m'
        C_MAGENTA=$'\033[35m'
        C_WHITE=$'\033[97m'
    fi
}

ui_init_colors

ui_clear() {
    if [[ -t 1 ]] && [[ "${WGADMIN_NO_CLEAR:-0}" != "1" ]]; then
        printf '\033[2J\033[H'
    fi
}

# Mueve el cursor al inicio sin borrar antes (para refresco en vivo sin parpadeo)
ui_home_cursor() {
    if [[ -t 1 ]] && [[ "${WGADMIN_NO_CLEAR:-0}" != "1" ]]; then
        printf '\033[H'
    fi
}

# Limpia desde el cursor hasta el final de la pantalla tras redibujar un frame
ui_clear_to_end() {
    if [[ -t 1 ]] && [[ "${WGADMIN_NO_CLEAR:-0}" != "1" ]]; then
        printf '\033[J'
    fi
}

ui_hr() {
    printf '%s────────────────────────────────────────────────────────────────%s\n' "${C_DIM}" "${C_RESET}"
}

ui_banner() {
    local active_summary="${1:-ninguno}"
    local badge
    badge="$(config_env_badge)"
    local badge_color="${C_YELLOW}"
    if [[ "${badge}" == "PRO" ]]; then
        badge_color="${C_GREEN}"
    elif [[ "${badge}" == "PRE" ]]; then
        badge_color="${C_MAGENTA}"
    fi

    printf '%s╭──────────────────────────────────────────────────────────────╮%s\n' "${C_CYAN}" "${C_RESET}"
    printf '%s│%s  %s⚡ admin-wireguard%s %s(v%s)%s   Entorno: %s[%s]%s\n' \
        "${C_CYAN}" "${C_RESET}" "${C_BOLD}${C_WHITE}" "${C_RESET}" \
        "${C_DIM}" "${WGADMIN_VERSION}" "${C_RESET}" \
        "${C_BOLD}${badge_color}" "${badge}" "${C_RESET}"
    printf '%s│%s  Túnel(es) activo(s): %s\n' \
        "${C_CYAN}" "${C_RESET}" "${active_summary}"
    printf '%s╰──────────────────────────────────────────────────────────────╯%s\n' "${C_CYAN}" "${C_RESET}"
}

ui_section() {
    local title="$1"
    printf '\n%s▸ %s%s\n' "${C_BOLD}${C_CYAN}" "${title}" "${C_RESET}"
    ui_hr
}

ui_ok() {
    printf '%s✔%s %s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "$1"
}

ui_warn() {
    printf '%s▲%s %s%s%s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}" "${C_YELLOW}" "$1" "${C_RESET}"
}

ui_error() {
    printf '%s✖%s %s%s%s\n' "${C_RED}${C_BOLD}" "${C_RESET}" "${C_RED}" "$1" "${C_RESET}" >&2
}

ui_info() {
    printf '%sℹ%s %s\n' "${C_BLUE}${C_BOLD}" "${C_RESET}" "$1"
}

ui_prompt() {
    local label="$1"
    local default_val="${2:-}"
    local answer=""
    if [[ -n "${default_val}" ]]; then
        printf '%s%s%s [%s]: ' "${C_BOLD}" "${label}" "${C_RESET}" "${default_val}" >&2
    else
        printf '%s%s%s: ' "${C_BOLD}" "${label}" "${C_RESET}" >&2
    fi
    IFS= read -r answer || true
    if [[ -z "${answer}" ]] && [[ -n "${default_val}" ]]; then
        answer="${default_val}"
    fi
    printf '%s' "${answer}"
}

ui_prompt_secret() {
    local label="$1"
    local answer=""
    printf '%s%s%s: ' "${C_BOLD}" "${label}" "${C_RESET}" >&2
    if [[ -t 0 ]]; then
        IFS= read -rs answer || true
        printf '\n' >&2
    else
        IFS= read -r answer || true
    fi
    printf '%s' "${answer}"
}

# Salida limpia de toda la aplicación desde cualquier ventana (tecla x/X)
ui_exit_app() {
    printf '\n'
    ui_info "Hasta pronto."
    exit 0
}

# Lee una sola tecla sin prompt ni Enter en TTY (y línea estándar en pipes/tests)
# Uso: ui_read_key [timeout_segundos]
ui_read_key() {
    local timeout_sec="${1:-}"
    local key=""
    if [[ -t 0 ]]; then
        if [[ -n "${timeout_sec}" ]]; then
            IFS= read -rsn1 -t "${timeout_sec}" key || return 1
        else
            IFS= read -rsn1 key || return 1
        fi
        # Consumir secuencias de escape (flechas) para no disparar opciones accidentales
        if [[ "${key}" == $'\033' ]]; then
            IFS= read -rsn2 -t 0.02 _ || true
            printf ''
            return 0
        fi
        printf '%s' "${key}"
        return 0
    fi
    IFS= read -r key || return 1
    printf '%s' "${key}"
    return 0
}

# Confirmación de acciones de riesgo: solo S=Si / N=No (mayúscula o minúscula, 1 tecla en TTY)
ui_confirm() {
    local question="$1"
    local default_yes="${2:-}"
    local answer=""

    printf '%s▲ %s (S=Si / N=No)%s ' "${C_YELLOW}${C_BOLD}" "${question}" "${C_RESET}" >&2

    if [[ -t 0 ]]; then
        while true; do
            IFS= read -rsn1 answer || { printf '\n' >&2; return 1; }
            case "${answer}" in
                s|S)
                    printf '%sS%s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" >&2
                    return 0
                    ;;
                n|N)
                    printf '%sN%s\n' "${C_RED}${C_BOLD}" "${C_RESET}" >&2
                    return 1
                    ;;
                "")
                    if [[ "${default_yes}" == "y" || "${default_yes}" == "s" ]]; then
                        printf '%sS%s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" >&2
                        return 0
                    elif [[ "${default_yes}" == "n" ]]; then
                        printf '%sN%s\n' "${C_RED}${C_BOLD}" "${C_RESET}" >&2
                        return 1
                    fi
                    ;;
            esac
        done
    fi

    IFS= read -r answer || true
    answer="${answer,,}"
    if [[ -z "${answer}" ]]; then
        [[ "${default_yes}" == "y" || "${default_yes}" == "s" ]]
        return $?
    fi
    [[ "${answer}" == "s" || "${answer}" == "si" || "${answer}" == "sí" || "${answer}" == "y" || "${answer}" == "yes" ]]
}

ui_pause() {
    if [[ -t 0 ]] && [[ "${WGADMIN_NO_PAUSE:-0}" != "1" ]]; then
        local key=""
        printf '\n%sPulsa cualquier tecla para continuar  |  [x] Salir%s' "${C_DIM}" "${C_RESET}"
        IFS= read -rsn1 key || true
        if [[ "${key}" == "x" || "${key}" == "X" ]]; then
            ui_exit_app
        fi
    fi
}

ui_format_bytes() {
    local bytes="${1:-0}"
    if ! [[ "${bytes}" =~ ^[0-9]+$ ]]; then
        printf '0 B'
        return 0
    fi
    awk -v b="${bytes}" '
        BEGIN {
            if (b >= 1073741824)      printf "%.2f GiB", b / 1073741824;
            else if (b >= 1048576)    printf "%.2f MiB", b / 1048576;
            else if (b >= 1024)       printf "%.2f KiB", b / 1024;
            else                      printf "%d B", b;
        }
    '
}

ui_format_handshake() {
    local epoch="${1:-0}"
    if ! [[ "${epoch}" =~ ^[0-9]+$ ]] || [[ "${epoch}" -eq 0 ]]; then
        printf 'sin handshake aún'
        return 0
    fi
    local now diff
    now="$(date +%s)"
    diff=$(( now - epoch ))
    if (( diff < 0 )); then
        diff=0
    fi
    if (( diff < 60 )); then
        printf 'hace %ds' "${diff}"
    elif (( diff < 3600 )); then
        printf 'hace %dm %ds' $(( diff / 60 )) $(( diff % 60 ))
    elif (( diff < 86400 )); then
        printf 'hace %dh %dm' $(( diff / 3600 )) $(( (diff % 3600) / 60 ))
    else
        printf 'hace %dd %dh' $(( diff / 86400 )) $(( (diff % 86400) / 3600 ))
    fi
}
