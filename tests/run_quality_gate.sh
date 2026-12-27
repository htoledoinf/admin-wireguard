#!/usr/bin/env bash
# Script maestro ejecutado dentro del contenedor Docker --target test (Quality Gate).

set -euo pipefail

PROJECT_ROOT="/srv/app"
export WGADMIN_ROOT="${PROJECT_ROOT}"
export WGADMIN_COV_FILE="/tmp/wgadmin_cov.log"
: > "${WGADMIN_COV_FILE}"

mkdir -p /tmp/wgadmin_home

printf '================================================================\n'
printf '  QUALITY GATE — admin-wireguard (Docker hardened --read-only)\n'
printf '================================================================\n\n'

printf '==> [Stage 1/3] Análisis estático estricto (ShellCheck)...\n'
shellcheck -x -S style \
    "${PROJECT_ROOT}/bin/wgadmin" \
    "${PROJECT_ROOT}/install.sh" \
    "${PROJECT_ROOT}/lib/"*.sh \
    "${PROJECT_ROOT}/scripts/run-tests.sh" \
    "${PROJECT_ROOT}/tests/run_quality_gate.sh"
printf '    OK: ShellCheck sin advertencias ni errores.\n\n'

printf '==> [Stage 2/3] Ejecutando pruebas unitarias, integración y seguridad (bats-core)...\n'
bats \
    "${PROJECT_ROOT}/tests/unit_security.bats" \
    "${PROJECT_ROOT}/tests/unit_browser.bats" \
    "${PROJECT_ROOT}/tests/unit_wireguard.bats" \
    "${PROJECT_ROOT}/tests/unit_logs.bats" \
    "${PROJECT_ROOT}/tests/unit_profiles.bats" \
    "${PROJECT_ROOT}/tests/unit_transfer.bats" \
    "${PROJECT_ROOT}/tests/unit_install.bats" \
    "${PROJECT_ROOT}/tests/integration_cli.bats" \
    "${PROJECT_ROOT}/tests/security_audit.bats"
printf '\n'

printf '==> [Stage 3/3] Ejecutando meta-pruebas (integridad, cobertura >= 80%% y mutación)...\n'
python3 "${PROJECT_ROOT}/tests/meta_suite_integrity.py"

printf '\n================================================================\n'
printf '  ✔ QUALITY GATE DOCKER SUPERADO AL 100%%\n'
printf '================================================================\n'
