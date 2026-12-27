# admin-wireguard (`wgadmin`)

Gestor interactivo y CLI en **Bash puro** para administrar perfiles cliente de WireGuard (`/etc/wireguard/*.conf`) en Linux, con interfaz visual limpia en terminal (colores ANSI + Unicode, cero dependencias externas extra) y flujo de entrega DevSecOps (`dev` → `pre` → `pro`).

---

## Características (Etapa 1)

- **Listar perfiles:** muestra todos los `.conf` en `/etc/wireguard`, indicando estado en vivo (`● ACTIVO` / `○ inactivo`), tipo de ruta (`Full-tunnel` / `Split-tunnel`) y `Endpoint`.
- **Activar / Desactivar (`wg-quick`):** soporta múltiples túneles activos, advirtiendo automáticamente posibles conflictos de ruta por defecto (`0.0.0.0/0` / `::/0`) y permitiendo desactivar los activos previos o mantener ambos.
- **Status y diagnóstico de conflictos:** muestra interfaz, IP asignada, clave pública, endpoint, último handshake, tráfico `RX`/`TX` y las **últimas 10 líneas de logs exclusivamente del túnel activo** (combinando salida capturada de `wg-quick`, `journalctl` y `dmesg` filtrado).
- **Crear / Modificar / Eliminar:**
  - Asistente guiado para crear perfiles (generando llaves con `wg genkey`/`wg pubkey` o pegando clave existente).
  - Edición segura en `$EDITOR` (`nano`/`vi`) como usuario normal, con backup previo, validación estricta de sintaxis antes de guardar y oferta de reinicio si el túnel está activo.
  - Eliminación con confirmación explícita, respaldo opcional, desactivación previa y borrado seguro (`shred -u`).
- **Exportar / Importar:** perfil individual (`.conf`) o backup completo (`.tar.gz`), con cifrado opcional **AES-256-CBC + PBKDF2** mediante `openssl`, permisos `600`, protección anti-Zip-Slip y protección contra sobrescritura accidental.

> **Etapa 2 incluida (`install.sh`):** instalador, actualizador y desinstalador automatizado con verificación e instalación oficial de WireGuard por distribución Linux, descarga desde GitHub (`git` + fallback `curl`), instalación aislada por entorno en `~/.local/bin/` y regla opcional validada con `visudo -cf` en `/etc/sudoers.d/`.

---

## Instalación Automatizada (`install.sh`)

### Desde copia local (ideal para probar `dev` / `pre`)
```bash
./install.sh install --env dev --local
./install.sh install --env pre --local
./install.sh install --env pro --local
```

### Desde tu repositorio GitHub (`admin-wireguard`)
```bash
# Instalación rápida directa (producción, rama pro -> comando wgadmin)
curl -fsSL https://raw.githubusercontent.com/htoledoinf/admin-wireguard/pro/install.sh | bash -s -- install --env pro

# O descargando el instalador
./install.sh install --env pro --repo https://github.com/htoledoinf/admin-wireguard.git

# Con instalación automática de WireGuard si falta y regla sudoers acotada
./install.sh install --env pro --repo git@github.com:htoledoinf/admin-wireguard.git --install-deps --with-sudoers

# Actualizar, diagnosticar o desinstalar un entorno sin afectar los demás
./install.sh update --env pro
./install.sh check
./install.sh uninstall --env dev
```

Tras instalar, recarga tu terminal (`source ~/.bashrc`) y ejecuta directamente `wgadmin` (o `wgadmin-dev` / `wgadmin-pre`).

---

## Entornos Aislados (`dev` → `pre` → `pro`)

| Entorno | Rama Git | Comando | Directorio de instalación | Estado y Logs |
| :--- | :--- | :--- | :--- | :--- |
| **`dev`** | `dev` | `wgadmin-dev` | `~/.local/share/admin-wireguard/dev/` | `~/.local/state/admin-wireguard/dev/` |
| **`pre`** | `pre` | `wgadmin-pre` | `~/.local/share/admin-wireguard/pre/` | `~/.local/state/admin-wireguard/pre/` |
| **`pro`** | `pro` | `wgadmin` | `~/.local/share/admin-wireguard/pro/` | `~/.local/state/admin-wireguard/pro/` |

---

## Uso rápido

### Menú interactivo
```bash
./bin/wgadmin
```

### Subcomandos CLI directos
```bash
./bin/wgadmin list
./bin/wgadmin up casa                 # o --switch / --keep-others
./bin/wgadmin toggle casa             # activa si está inactivo o desactiva si está activo
./bin/wgadmin status                  # estado, tráfico y últimas 10 líneas del túnel activo
./bin/wgadmin logs casa 10
./bin/wgadmin down casa
./bin/wgadmin create
./bin/wgadmin edit casa
./bin/wgadmin delete casa
./bin/wgadmin export --profile casa --encrypt --output ~/casa.conf.enc
./bin/wgadmin import ~/casa.conf.enc
```

### Uso rápido desde `~/.bashrc` (antes de la Etapa 2)
```bash
alias wgadmin-dev='/ruta/al/repo/bin/wgadmin'
```

---

## Quality Gate (Pruebas + Seguridad + Meta-pruebas)

Ejecuta el Quality Gate completo dentro de Docker (`--read-only`, `--cap-drop ALL`, `--no-new-privileges`):

```bash
./scripts/run-tests.sh
```

Consulta [docs/TESTING.md](./docs/TESTING.md) y [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md) para más detalles.
