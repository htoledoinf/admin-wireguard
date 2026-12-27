#!/usr/bin/env python3
"""Meta-pruebas ('pruebas de las pruebas') para admin-wireguard:
1. Existencia de archivos de prueba obligatorios.
2. Auditoría sintáctica de cada @test en tests/*.bats (sin vacíos, sin skip, con aserciones reales).
3. Cálculo de cobertura real de líneas ejecutables en bin/wgadmin y lib/*.sh (>= 80%).
4. Pruebas de mutación controlada verificando que los tests FALLAN ante defectos reales inyectados.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PROJECT_ROOT = Path(os.environ.get("WGADMIN_ROOT", "/srv/app")).resolve()
COV_FILE = Path(os.environ.get("WGADMIN_COV_FILE", "/tmp/wgadmin_cov.log"))
MIN_COVERAGE = 80.0

REQUIRED_TEST_FILES = [
    "tests/unit_security.bats",
    "tests/unit_browser.bats",
    "tests/unit_wireguard.bats",
    "tests/unit_logs.bats",
    "tests/unit_profiles.bats",
    "tests/unit_transfer.bats",
    "tests/unit_install.bats",
    "tests/integration_cli.bats",
    "tests/security_audit.bats",
]

ASSERTION_PATTERNS = re.compile(
    r"(\[\s|\[\[\s|\btest\b|\bgrep\b|\bcmp\b|\bassert_|! |\bstat\b)"
)


def check_required_files() -> None:
    print("==> [Meta 1/4] Verificando existencia de archivos de prueba obligatorios...")
    missing = [f for f in REQUIRED_TEST_FILES if not (PROJECT_ROOT / f).is_file()]
    if missing:
        raise AssertionError(f"Faltan archivos de prueba obligatorios: {missing}")
    print(f"    OK: {len(REQUIRED_TEST_FILES)} archivos de prueba presentes.")


def audit_bats_files() -> None:
    print("==> [Meta 2/4] Auditando integridad de casos @test en tests/*.bats...")
    total_tests = 0
    errors: list[str] = []

    for rel_path in REQUIRED_TEST_FILES:
        fpath = PROJECT_ROOT / rel_path
        lines = fpath.read_text(encoding="utf-8").splitlines()
        in_test = False
        test_name = ""
        body_lines: list[str] = []

        for line in lines:
            stripped = line.strip()
            if stripped.startswith("@test "):
                in_test = True
                test_name = stripped
                body_lines = []
                total_tests += 1
                continue
            if in_test:
                if stripped == "}":
                    # Validar cuerpo del test
                    code_lines = [
                        b for b in body_lines if b and not b.startswith("#")
                    ]
                    if not code_lines:
                        errors.append(f"{rel_path}: test vacío -> {test_name}")
                    if any(re.match(r"^skip(\s|$)", b) for b in code_lines):
                        errors.append(f"{rel_path}: contiene 'skip' prohibido -> {test_name}")
                    if not any(ASSERTION_PATTERNS.search(b) for b in code_lines):
                        errors.append(f"{rel_path}: sin aserciones reales -> {test_name}")
                    in_test = False
                else:
                    body_lines.append(stripped)

    if total_tests < 20:
        errors.append(f"Cantidad insuficiente de tests ({total_tests} < 20).")
    if errors:
        raise AssertionError("Fallos de auditoría de tests:\n  - " + "\n  - ".join(errors))
    print(f"    OK: {total_tests} casos @test auditados (0 vacíos, 0 skips, todos con aserciones reales).")


def is_executable_bash_line(line: str, in_heredoc: bool) -> bool:
    if in_heredoc:
        return False
    s = line.strip()
    if not s or s.startswith("#"):
        return False
    # Definiciones de función, cierres de bloque y palabras clave estructurales que Bash no traza como comando
    structural_exact = {
        "{", "}", "then", "else", "fi", "do", "done", "esac", ";;", "(", ")", "in"
    }
    if s in structural_exact:
        return False
    if re.match(r"^[A-Za-z_][A-Za-z0-9_]*\(\)\s*\{?$", s):
        return False
    if re.match(r"^[^\s()]+\)\s*$", s):  # Etiqueta case: foo)
        return False
    if s.startswith("local ") and "=" not in s:
        return False
    if s.startswith("elif "):
        return False
    if s.startswith("case ") or s.startswith("while ") or s.startswith("for ") or s.startswith("if "):
        return False
    if s.startswith("EOF"):
        return False
    # Continuaciones de línea puramente de argumentos
    if s.startswith('"') or s.startswith("'") or s.startswith("-"):
        return False
    return True


def collect_executable_lines(script_path: Path) -> set[int]:
    lines = script_path.read_text(encoding="utf-8").splitlines()
    executable: set[int] = set()
    in_heredoc = False
    heredoc_delim = ""

    for idx, line in enumerate(lines, start=1):
        stripped = line.strip()
        if in_heredoc:
            if stripped == heredoc_delim:
                in_heredoc = False
                heredoc_delim = ""
            continue
        m = re.search(r"<<-?\s*['\"]?([A-Za-z0-9_]+)['\"]?", line)
        if m and not stripped.startswith("#"):
            executable.add(idx)
            in_heredoc = True
            heredoc_delim = m.group(1)
            continue
        if is_executable_bash_line(line, False):
            executable.add(idx)
    return executable


def check_coverage() -> None:
    print("==> [Meta 3/4] Calculando cobertura real sobre bin/wgadmin y lib/*.sh...")
    if not COV_FILE.is_file():
        raise AssertionError(f"Archivo de cobertura no encontrado: {COV_FILE}")

    hit_lines: dict[str, set[int]] = {}
    cov_re = re.compile(r"^\+*COV:([^:]+):(\d+):")
    for raw in COV_FILE.read_text(encoding="utf-8", errors="ignore").splitlines():
        m = cov_re.match(raw)
        if not m:
            continue
        src_path = Path(m.group(1)).resolve()
        try:
            rel = str(src_path.relative_to(PROJECT_ROOT))
        except ValueError:
            continue
        hit_lines.setdefault(rel, set()).add(int(m.group(2)))

    targets = [PROJECT_ROOT / "bin/wgadmin", PROJECT_ROOT / "install.sh"] + sorted((PROJECT_ROOT / "lib").glob("*.sh"))
    total_exec = 0
    total_hit = 0

    print(f"    {'Archivo':<24} {'Cubiertas':>10} {'Total':>8} {'Cobertura':>10}")
    print("    " + "-" * 56)
    for t in targets:
        rel = str(t.relative_to(PROJECT_ROOT))
        exec_set = collect_executable_lines(t)
        hits = hit_lines.get(rel, set()) & exec_set
        pct = (len(hits) / len(exec_set) * 100.0) if exec_set else 100.0
        total_exec += len(exec_set)
        total_hit += len(hits)
        print(f"    {rel:<24} {len(hits):>10} {len(exec_set):>8} {pct:>9.1f}%")

    global_pct = (total_hit / total_exec * 100.0) if total_exec else 0.0
    print("    " + "-" * 56)
    print(f"    {'TOTAL':<24} {total_hit:>10} {total_exec:>8} {global_pct:>9.1f}%")

    if global_pct < MIN_COVERAGE:
        raise AssertionError(
            f"Cobertura global insuficiente: {global_pct:.1f}% < {MIN_COVERAGE:.1f}% requerido."
        )
    print(f"    OK: Cobertura global {global_pct:.1f}% >= {MIN_COVERAGE:.1f}%.")


def run_mutation_tests() -> None:
    print("==> [Meta 4/4] Ejecutando pruebas de mutación controlada...")
    mutants = [
        (
            "M1_bypass_profile_name_validation",
            "lib/security.sh",
            '    if [[ "${name}" == *".."* ]] || [[ "${name}" == *"/"* ]] || [[ "${name}" == *"\\\\"* ]]; then\n        return 1\n    fi',
            "    return 0 # MUTANT",
            "tests/security_audit.bats",
        ),
        (
            "M2_disable_secret_redaction",
            "lib/security.sh",
            "        -e 's/(PrivateKey[[:space:]]*=[[:space:]]*)[^[:space:]]+/\\1[REDACTED]/Ig' \\",
            "        -e 's/NOOP_MUTANT/NOOP_MUTANT/g' \\",
            "tests/security_audit.bats",
        ),
        (
            "M3_break_default_route_detection",
            "lib/wireguard.sh",
            "    printf '%s\\n' \"${content}\" | grep -Eq '^[[:space:]]*AllowedIPs[[:space:]]*=.*(0\\.0\\.0\\.0/0|::/0)'",
            "    return 1 # MUTANT",
            "tests/unit_wireguard.bats",
        ),
        (
            "M4_bypass_tar_zipslip_check",
            "lib/transfer.sh",
            '        if [[ "${entry}" == /* ]] || [[ "${entry}" == *".."* ]] || [[ "${entry}" == *"/"* ]]; then\n            ui_error "Entrada insegura detectada en el archivo tar.gz: \'${entry}\'."\n            return 1\n        fi',
            "        : # MUTANT",
            "tests/security_audit.bats",
        ),
        (
            "M5_bypass_visudo_validation",
            "install.sh",
            '        if ! "${INSTALL_VISUDO_BIN}" -cf "${tmp_sudoers}" >/dev/null 2>&1; then\n            inst_error "La regla sudoers falló la validación de \'${INSTALL_VISUDO_BIN} -cf\'. No se aplicó ningún cambio."\n            return 1\n        fi',
            "        : # MUTANT",
            "tests/unit_install.bats",
        ),
    ]

    with tempfile.TemporaryDirectory(prefix="wgadmin_mut_") as tmpdir:
        tmp_root = Path(tmpdir) / "app"
        for sub in ("bin", "lib", "tests", "docs", "scripts"):
            shutil.copytree(PROJECT_ROOT / sub, tmp_root / sub)
        for root_file in ("install.sh", ".gitignore", ".dockerignore", "Dockerfile", "README.md", "CHANGELOG.md", "CONTRIBUTING.md"):
            if (PROJECT_ROOT / root_file).exists():
                shutil.copy2(PROJECT_ROOT / root_file, tmp_root / root_file)

        for name, target_rel, old_code, new_code, test_rel in mutants:
            target_file = tmp_root / target_rel
            original = target_file.read_text(encoding="utf-8")
            if old_code not in original:
                raise AssertionError(f"Mutante {name}: patrón original no encontrado en {target_rel}")
            target_file.write_text(original.replace(old_code, new_code, 1), encoding="utf-8")

            env = os.environ.copy()
            env.pop("WGADMIN_COV_FILE", None)
            env.pop("BASH_ENV", None)
            env["WGADMIN_ROOT"] = str(tmp_root)

            proc = subprocess.run(
                ["bats", str(tmp_root / test_rel)],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                check=False,
            )
            # Restaurar archivo antes del siguiente mutante
            target_file.write_text(original, encoding="utf-8")

            if proc.returncode == 0:
                raise AssertionError(
                    f"MUTANTE SOBREVIVIÓ ({name}): los tests de {test_rel} pasaron pese al bug inyectado!"
                )
            print(f"    OK: Mutante '{name}' detectado y eliminado por {test_rel}.")


def main() -> int:
    check_required_files()
    audit_bats_files()
    check_coverage()
    run_mutation_tests()
    print("\n✔ TODAS LAS META-PRUEBAS SUPERADAS.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except AssertionError as exc:
        print(f"\n✖ FALLO EN META-PRUEBAS: {exc}", file=sys.stderr)
        sys.exit(1)
