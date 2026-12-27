# Changelog

Todos los cambios notables en este proyecto se documentan en este archivo siguiendo [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- **Etapa 1 — Core modular en Bash puro (`bin/wgadmin` + `lib/*.sh`):**
  - Interfaz visual ANSI/Unicode con menú interactivo por submenús limpios (limpieza de pantalla en cada transición y opción `0) Volver`), vista de perfiles con **actualización automática en vivo cada 1 segundo** y toggle integrado de activar/desactivar túnel, navegador interactivo de directorios y archivos (`lib/browser.sh`) para exportar/importar, y soporte completo de subcomandos CLI (`list`, `up`, `down`, `toggle`, `status`, `logs`, `create`, `edit`, `delete`, `export`, `import`).
  - Detección de túneles activos simultáneos con advertencia ante conflictos de ruta `0.0.0.0/0` y elección interactiva (`--switch` / `--keep-others`).
  - Vista `status` con IP, clave pública, endpoint, último handshake, tráfico `RX`/`TX` y últimas 10 líneas de logs filtradas exclusivamente por el túnel activo (`wg-quick` + `journalctl` + `dmesg`).
  - Asistente guiado de creación de perfiles (`wg genkey`/`wg pubkey`), edición segura en `$EDITOR` con backup previo y validación de sintaxis, y eliminación segura con `shred`.
  - Exportación e importación de perfiles individuales (`.conf`) y backups completos (`.tar.gz`) con cifrado opcional AES-256-CBC + PBKDF2 vía `openssl` y protección anti-Zip-Slip.
- **Seguridad y Quality Gate DevSecOps:**
  - Validación estricta de nombres de interfaz (`IFNAMSIZ <= 15`), elevación granular con `sudo --`, redacción automática de `PrivateKey`/`PresharedKey` en logs y archivos temporales con `chmod 600` + limpieza `trap`.
  - `Dockerfile` multi-stage (`base`/`test`/`prod`) hardened (`USER 10001:10001`, `HEALTHCHECK`, sin `:latest`).
  - Suite completa de pruebas `bats-core` con mocks deterministas, `shellcheck`, cobertura real `>= 80%` y meta-pruebas con mutación controlada (`./scripts/run-tests.sh`).
  - Documentación estándar (`README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `docs/ARCHITECTURE.md`, `docs/TESTING.md`, `.github/pull_request_template.md`).
