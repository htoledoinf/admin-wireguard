# shellcheck shell=bash
# Configuración global y rutas por entorno para admin-wireguard (wgadmin).

# shellcheck disable=SC2034
readonly WGADMIN_APP_NAME="admin-wireguard"
# shellcheck disable=SC2034
readonly WGADMIN_VERSION="0.1.0-dev"

# Entorno activo (dev | pre | pro)
WGADMIN_ENV="${WGADMIN_ENV:-dev}"

# Rutas principales (sobreescribibles para entornos de prueba)
WGADMIN_WG_DIR="${WGADMIN_WG_DIR:-/etc/wireguard}"
WGADMIN_STATE_BASE="${WGADMIN_STATE_BASE:-${XDG_STATE_HOME:-${HOME}/.local/state}/admin-wireguard}"
WGADMIN_STATE_DIR="${WGADMIN_STATE_DIR:-${WGADMIN_STATE_BASE}/${WGADMIN_ENV}}"
WGADMIN_LOG_DIR="${WGADMIN_LOG_DIR:-${WGADMIN_STATE_DIR}/logs}"
WGADMIN_BACKUP_DIR="${WGADMIN_BACKUP_DIR:-${WGADMIN_STATE_DIR}/backups}"
WGADMIN_DEFAULT_LOG_LINES="${WGADMIN_DEFAULT_LOG_LINES:-10}"
WGADMIN_REFRESH_INTERVAL="${WGADMIN_REFRESH_INTERVAL:-1}"

# Código interno de salida inmediata de toda la aplicación (tecla 'x'/'X' desde cualquier ventana)
# shellcheck disable=SC2034
readonly WGADMIN_EXIT_APP_CODE=42

# Binarios externos (inyectables mediante variables para pruebas con mocks)
WG_BIN="${WG_BIN:-wg}"
WG_QUICK_BIN="${WG_QUICK_BIN:-wg-quick}"
IP_BIN="${IP_BIN:-ip}"
OPENSSL_BIN="${OPENSSL_BIN:-openssl}"
JOURNALCTL_BIN="${JOURNALCTL_BIN:-journalctl}"
DMESG_BIN="${DMESG_BIN:-dmesg}"
SUDO_BIN="${SUDO_BIN:-sudo}"

# Permite desactivar sudo explícitamente en pruebas aisladas con directorios temporales
WGADMIN_NO_SUDO="${WGADMIN_NO_SUDO:-0}"

# Manifiesto de archivos/directorios temporales creados durante la sesión (persiste a través de subshells)
WGADMIN_TEMP_MANIFEST="${WGADMIN_TEMP_MANIFEST:-${TMPDIR:-/tmp}/.wgadmin_temps_${$}.manifest}"

config_env_badge() {
    case "${WGADMIN_ENV}" in
        pro) printf 'PRO' ;;
        pre) printf 'PRE' ;;
        *)   printf 'DEV' ;;
    esac
}
