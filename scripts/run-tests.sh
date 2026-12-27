#!/usr/bin/env bash
# Quality Gate obligatorio de admin-wireguard:
# 1. Ejecuta ShellCheck, pruebas unitarias/integración/seguridad, cobertura >= 80% y meta-pruebas
#    dentro de un contenedor Docker hardened (--read-only, --cap-drop ALL, --no-new-privileges).
# 2. Ejecuta la auditoría estática DevSecOps si está disponible en el host.

set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -P "${SCRIPT_DIR}/.." && pwd)"
IMAGE_TAG="${WGADMIN_TEST_IMAGE:-admin-wireguard:test}"

printf '==> [1/3] Construyendo imagen Docker de Quality Gate (%s)...\n' "${IMAGE_TAG}"
docker build --target test -t "${IMAGE_TAG}" "${PROJECT_ROOT}"

printf '\n==> [2/3] Ejecutando Quality Gate en contenedor hardened (--read-only, --cap-drop ALL)...\n'
docker run --rm \
    --read-only \
    --tmpfs /tmp:size=64m,mode=1777,exec \
    --security-opt no-new-privileges:true \
    --cap-drop ALL \
    "${IMAGE_TAG}"

printf '\n==> [3/3] Ejecutando auditoría estática DevSecOps...\n'
AUDIT_SCRIPT="${HOME}/.gemini/config/skills/devsecops-delivery-workflow/scripts/audit_security.py"
if [[ -f "${AUDIT_SCRIPT}" ]]; then
    python3 "${AUDIT_SCRIPT}" --project "${PROJECT_ROOT}"
else
    printf 'INFO: Auditor externo no encontrado en %s; validaciones locales ya ejecutadas en Docker.\n' "${AUDIT_SCRIPT}"
fi

printf '\n✔ QUALITY GATE COMPLETO SUPERADO SIN FALLOS.\n'
