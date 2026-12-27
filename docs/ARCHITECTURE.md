# Arquitectura — `admin-wireguard`

## 1. Visión general

`admin-wireguard` (`wgadmin`) es una herramienta modular escrita en **Bash puro** orientada a gestionar perfiles cliente WireGuard en máquinas Linux sin dependencias externas pesadas.

```mermaid
flowchart TD
    User["Usuario en Terminal (Bash)"] --> CLI["bin/wgadmin<br/>(Menú Interactivo + Subcomandos CLI)"]
    CLI --> Config["lib/config.sh<br/>(Entorno dev/pre/pro y rutas)"]
    CLI --> UI["lib/ui.sh<br/>(ANSI, Unicode, prompts, formatos)"]
    CLI --> WG["lib/wireguard.sh<br/>(list, up, down, status, conflictos)"]
    CLI --> Prof["lib/profiles.sh<br/>(create, edit, delete)"]
    CLI --> Trans["lib/transfer.sh<br/>(export, import, AES-256)"]
    Trans --> Browser["lib/browser.sh<br/>(Navegador de directorios y archivos)"]

    WG --> Sec["lib/security.sh<br/>(Validación, sudo --, redact, mktemp 600)"]
    WG --> Logs["lib/logs.sh<br/>(Logs exclusivos del túnel activo)"]
    Prof --> Sec
    Prof --> Logs
    Trans --> Sec
    Trans --> Logs

    Sec --> Sudo["sudo -- (granular)"]
    Sudo --> WGTools["wg / wg-quick / /etc/wireguard/*.conf"]
    Logs --> LocalLog["~/.local/state/admin-wireguard/<env>/logs/<tunel>.log"]
    Logs --> SysLog["journalctl / dmesg (filtrado por interfaz activa)"]
    Trans --> OpenSSL["openssl enc (AES-256-CBC + PBKDF2)"]
```

## 2. Flujo del Instalador (`install.sh` — Etapa 2)

```mermaid
flowchart LR
    Inst["install.sh<br/>(install | update | uninstall | check)"] --> Deps["Check WireGuard<br/>(/etc/os-release -> repo oficial)"]
    Inst --> Src["Obtener código<br/>(--local | git clone | curl tarball)"]
    Src --> Share["~/.local/share/admin-wireguard/<env>/"]
    Share --> Bin["Wrapper ~/.local/bin/wgadmin[-dev|-pre]<br/>(fija WGADMIN_ENV)"]
    Inst --> Bashrc["~/.bashrc<br/>(bloque PATH idempotente)"]
    Inst --> Sudoers["Opcional: /etc/sudoers.d/<br/>(validado con visudo -cf, chmod 440)"]
```

## 3. Decisiones arquitectónicas clave

1. **Elevación granular con `sudo --`:**
   - El script se ejecuta como el usuario normal para que `$EDITOR`, rutas de exportación/importación, backups y logs pertenezcan al usuario real.
   - Solo se elevan privilegios mediante `sec_run_privileged` en llamadas a `wg`, `wg-quick` y lectura/escritura de `/etc/wireguard`.
2. **Activación vía `wg-quick` + Logs dedicados por túnel activo:**
   - Se utiliza `wg-quick up/down` directamente para máxima portabilidad (con o sin `systemd`).
   - Cada activación/desactivación captura `stdout`/`stderr` y lo registra redactado en `~/.local/state/admin-wireguard/<env>/logs/<iface>.log` (`chmod 600`).
   - `wgadmin status` combina esos registros con `journalctl -u wg-quick@<iface>` y `dmesg` filtrado exclusivamente por el túnel activo, mostrando las últimas 10 líneas para diagnosticar conflictos de activación (`RTNETLINK`, rutas duplicadas, DNS).
3. **Lectura determinista de tráfico (`wg show <iface> dump`):**
   - Usa la salida TSV oficial de `wg show <iface> dump`, evitando fragilidad de parseo por idioma o formato humano, y descartando siempre el campo `private-key`.
4. **Cifrado seguro en Exportar/Importar:**
   - Usa `openssl enc -aes-256-cbc -pbkdf2 -iter 100000 -salt` pasando la contraseña mediante archivo temporal `chmod 600` (`-pass file:...`) para nunca exponer contraseñas en `ps` / argumentos de proceso.
   - Antes de extraer un `.tar.gz`, inspecciona todas las entradas con `tar -tzf` para bloquear Zip-Slip (`..`), rutas absolutas y archivos que no sean `*.conf`.
5. **Aislamiento de entornos (`dev`, `pre`, `pro`):**
   - Cada entorno mantiene su propio directorio de instalación (`~/.local/share/admin-wireguard/<env>`), estado/logs (`~/.local/state/admin-wireguard/<env>`) y comando (`wgadmin-dev`, `wgadmin-pre`, `wgadmin`).
