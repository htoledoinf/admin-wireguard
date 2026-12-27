# Estrategia de Pruebas y Quality Gate — `admin-wireguard`

## 1. Principio rector
Ningún cambio en `dev` puede promoverse a `pre` o `pro` sin superar el Quality Gate completo en Docker hardened:

```bash
./scripts/run-tests.sh
```

El contenedor de pruebas se ejecuta con exactamente las mismas restricciones que producción:
- `--read-only` (sistema de archivos raíz inmutable)
- `--tmpfs /tmp:size=64m,mode=1777,exec`
- `--security-opt no-new-privileges:true`
- `--cap-drop ALL`
- Usuario no-root `10001:10001`

---

## 2. Capas del Quality Gate

### Capa 1 — Análisis Estático (`ShellCheck`)
Se ejecuta `shellcheck -x -S style` sobre `bin/wgadmin`, todos los módulos `lib/*.sh`, `scripts/run-tests.sh` y `tests/run_quality_gate.sh` con política de **0 advertencias**.

### Capa 2 — Pruebas Unitarias y de Integración (`bats-core`)
Todas las pruebas corren en un entorno completamente aislado bajo `/tmp` con *mocks* deterministas de `wg`, `wg-quick`, `ip`, `journalctl`, `dmesg` y `sudo` (nunca se toca `/etc/wireguard` ni la red del host):
- `tests/unit_security.bats`: validación de nombres `IFNAMSIZ`, sintaxis `.conf`, redacción de secretos, temporales `600`/`700`, `sudo --`, formateadores UI.
- `tests/unit_wireguard.bats`: `list`, `up`, detección de conflictos `0.0.0.0/0` (`--switch` y `--keep-others`), fallo de `wg-quick`, `down`, `status` y tráfico.
- `tests/unit_logs.bats`: aislamiento estricto de logs por túnel activo, límite exacto a 10 líneas, combinación con `journalctl`/`dmesg` y redacción de claves.
- `tests/unit_profiles.bats`: creación guiada (`genkey`/`pubkey` y clave pegada), edición vía `$EDITOR` con backup y rollback ante sintaxis inválida, eliminación segura.
- `tests/unit_transfer.bats`: exportación/importación `.conf` y `.tar.gz`, plano y cifrado real AES-256-CBC con `openssl`, rechazo de contraseña errónea y anti-sobrescritura.
- `tests/unit_browser.bats`: navegador interactivo paginado de directorios y archivos sin Enter.
- `tests/unit_install.bats`: instalador `install.sh` (aislamiento `dev`/`pre`/`pro`, detección e instalación oficial por distro Linux, `git`/fallback `curl`, idempotencia en `.bashrc`, validación estricta `visudo -cf`, `update`/`check`/`uninstall`).
- `tests/integration_cli.bats`: flujo end-to-end por subcomandos CLI y navegación por menú interactivo vía `stdin`.

### Capa 3 — Pruebas Automatizadas de Seguridad (`tests/security_audit.bats`)
- Bloqueo de path traversal (`../etc/passwd`, `a/b`, `..`) e inyección de comandos (`casa;id`, `$(whoami)`).
- Bloqueo de Zip-Slip (`../evil.conf`), rutas absolutas (`/tmp/abs.conf`) y archivos no `.conf` dentro de paquetes `.tar.gz`.
- Verificación de cero fugas de `PrivateKey` / `PresharedKey` en salidas y logs.
- Verificación de hardening de `Dockerfile`, `.gitignore` y ausencia de secretos o `eval` peligroso.

### Capa 4 — Meta-pruebas (`tests/meta_suite_integrity.py`)
1. **Existencia:** comprueba que ningún archivo de prueba requerido fue eliminado.
2. **Auditoría de `@test`:** prohíbe tests vacíos, prohíbe `skip` y exige aserciones reales en cada caso.
3. **Cobertura real (`>= 80%`):** instrumenta las ejecuciones de Bash mediante `BASH_XTRACEFD` (compatible con `--cap-drop ALL`) y mide cobertura línea por línea sobre `bin/wgadmin` y `lib/*.sh`.
4. **Mutación controlada:** inyecta 5 defectos reales en copias temporales de los módulos críticos (bypass de validación de nombre, desactivación de redacción de secretos, rotura de detección `0.0.0.0/0`, bypass anti-Zip-Slip y bypass de validación `visudo -cf` en `install.sh`) y exige que los tests correspondientes **fallen**.
