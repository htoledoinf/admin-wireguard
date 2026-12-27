# Changelog

Todos los cambios notables en este proyecto se documentan en este archivo siguiendo [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.0] - 2026-12-27

### Added
- **Etapa 1 — Core modular en Bash puro (`bin/wgadmin` + `lib/*.sh`):**
  - Interfaz visual ANSI/Unicode limpia sin prompts en los menús (pulsación directa de 1 tecla sin Enter en TTY con paginación automática `[<]`/`[>]`, limpieza de pantalla por transición, ventanas dedicadas numeradas para activar/desactivar y status, `0) Volver` y salida global inmediata con `x`/`X` desde cualquier ventana), confirmaciones `(S=Si / N=No)` únicamente para acciones de riesgo (desactivar, cambiar túnel activo, eliminar perfil), vista de perfiles con **actualización automática en vivo cada 1 segundo**, navegador interactivo paginado de directorios y archivos (`lib/browser.sh`) y soporte completo de subcomandos CLI (`list`, `up`, `down`, `toggle`, `status`, `logs`, `create`, `edit`, `delete`, `export`, `import`).
  - Detección de túneles activos simultáneos con advertencia ante conflictos de ruta `0.0.0.0/0` y elección interactiva (`--switch` / `--keep-others`).
  - Vista `status` con IP, clave pública, endpoint, último handshake, tráfico `RX`/`TX` y últimas 10 líneas de logs filtradas exclusivamente por el túnel activo (`wg-quick` + `journalctl` + `dmesg`).
  - Asistente guiado de creación de perfiles (`wg genkey`/`wg pubkey`), edición segura en `$EDITOR` con backup previo y validación de sintaxis, y eliminación segura con `shred`.
  - Exportación e importación de perfiles individuales (`.conf`) y backups completos (`.tar.gz`) con cifrado opcional AES-256-CBC + PBKDF2 vía `openssl` y protección anti-Zip-Slip.
- **Etapa 2 — Instalador automatizado (`install.sh`):**
  - Comandos `install`, `update`, `uninstall` y `check` con aislamiento de entornos (`dev` → `wgadmin-dev`, `pre` → `wgadmin-pre`, `pro` → `wgadmin`) en `~/.local/share/admin-wireguard/<env>/` y wrappers en `~/.local/bin/`.
  - Descarga desde GitHub compatible con repositorios públicos y privados (`git clone --branch <env>`) con fallback `curl` tarball para repos públicos, más modo `--local` para pruebas locales.
  - Verificación de WireGuard (`wg`, `wg-quick`) e instalación opcional desde repositorios oficiales de la distribución Linux detectada en `/etc/os-release` (Debian/Ubuntu, Fedora, RHEL/Rocky/Alma, Arch, openSUSE, Alpine).
  - Configuración idempotente de `$PATH` en `~/.bashrc` y regla opcional acotada en `/etc/sudoers.d/admin-wireguard-<user>` validada obligatoriamente con `visudo -cf` (`chmod 440`).
- **Seguridad y Quality Gate DevSecOps:**
  - Validación estricta de nombres de interfaz (`IFNAMSIZ <= 15`), elevación granular con `sudo --`, redacción automática de `PrivateKey`/`PresharedKey` en logs y archivos temporales con `chmod 600` + limpieza `trap`.
  - `Dockerfile` multi-stage (`base`/`test`/`prod`) hardened (`USER 10001:10001`, `HEALTHCHECK`, sin `:latest`).
  - Suite completa de pruebas `bats-core` con mocks deterministas, `shellcheck`, cobertura real `>= 80%` y meta-pruebas con mutación controlada (`./scripts/run-tests.sh`).
  - Documentación estándar (`README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `docs/ARCHITECTURE.md`, `docs/TESTING.md`, `.github/pull_request_template.md`).
