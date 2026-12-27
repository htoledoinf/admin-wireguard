# Guía de Contribución (`admin-wireguard`)

## 1. Modelo de Ramas (`dev` → `pre` → `pro`)
- **`dev`:** rama de desarrollo diario. Todo cambio nuevo entra aquí primero.
- **`pre`:** rama de validación pre-productiva. Recibe únicamente merges desde `dev` con el Quality Gate en verde.
- **`pro`:** rama estable de producción. Nunca se hacen commits directos a `pro`; solo promociones desde `pre` etiquetadas con SemVer (`vX.Y.Z`).

## 2. Conventional Commits
Usa prefijos consistentes en todos los commits:
- `feat(scope): ...` — nueva funcionalidad
- `fix(scope): ...` — corrección de bug
- `security(scope): ...` — controles de seguridad, mitigaciones o tests de seguridad
- `test(scope): ...` — pruebas unitarias, integración o meta-pruebas
- `docs(scope): ...` — documentación
- `chore(scope): ...` — Docker, scripts de soporte, configuración

## 3. Política de Secretos
- **Nunca** subir archivos `.conf` reales, `.env`, claves privadas (`*.key`, `*.pem`), ni respaldos cifrados/planos (`*.enc`, `backups/`) al repositorio.
- Cualquier texto enviado a logs debe pasar por `sec_redact_secrets`.
- Toda operación con temporales sensibles debe usar `sec_mktemp_file` (`chmod 600`) y limpiarse mediante `sec_secure_delete_file` / `trap sec_cleanup_temps`.

## 4. Quality Gate Obligatorio
Antes de abrir un PR o promover entre entornos, debe pasar al 100%:
```bash
./scripts/run-tests.sh
```
Esto garantiza:
1. `shellcheck -x -S style` con 0 advertencias.
2. Todas las pruebas unitarias, integración y seguridad (`bats-core`) en verde dentro de Docker `--read-only --cap-drop ALL`.
3. Meta-pruebas (cero tests vacíos/skips, cobertura real `>= 80%`, 100% de mutantes eliminados).
4. Auditoría estática DevSecOps con 0 hallazgos.
