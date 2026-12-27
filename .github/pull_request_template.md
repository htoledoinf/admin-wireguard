## Descripción del cambio

- **Entorno origen → destino:** (`dev → pre` | `pre → pro`)
- **Resumen:**

## Tipo de cambio
- [ ] `feat`: Nueva funcionalidad
- [ ] `fix`: Corrección de error
- [ ] `security`: Endurecimiento o corrección de seguridad
- [ ] `test`: Pruebas o meta-pruebas
- [ ] `docs`: Documentación
- [ ] `chore`: Infraestructura / Docker / CI

## Checklist obligatorio del Quality Gate
- [ ] `./scripts/run-tests.sh` ejecutado y 100% en verde (ShellCheck, bats-core, seguridad, cobertura >= 80% y meta-pruebas).
- [ ] Sin secretos, archivos `.conf`, `.env`, `*.key` ni `*.enc` incluidos en el diff.
- [ ] `CHANGELOG.md` y documentación (`README.md`, `docs/`) actualizados según corresponda.
- [ ] Validado manualmente en el entorno correspondiente (`wgadmin-dev` / `wgadmin-pre`).
