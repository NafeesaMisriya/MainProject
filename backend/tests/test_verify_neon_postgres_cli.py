"""CLI, event-loop, resumability, and cleanup tests for backend/scripts/verify_neon_postgres.py."""

from __future__ import annotations

import asyncio
import importlib.util
import selectors
import subprocess
import sys
from pathlib import Path

import pytest
from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, text

BACKEND_DIR = Path(__file__).resolve().parents[1]
SCRIPT_PATH = BACKEND_DIR / "scripts" / "verify_neon_postgres.py"


def _load_module():
    spec = importlib.util.spec_from_file_location("verify_neon_postgres", SCRIPT_PATH)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_script_has_no_syntax_warning_and_exposes_both_flags() -> None:
    proc = subprocess.run(
        [sys.executable, "-W", "error::SyntaxWarning", str(SCRIPT_PATH), "--help"],
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode == 0, proc.stderr
    assert "--inspect-only" in proc.stdout
    assert "--init-and-verify" in proc.stdout
    assert "SyntaxWarning" not in proc.stderr


def test_run_async_for_psycopg_uses_selector_event_loop_on_windows(monkeypatch) -> None:
    mod = _load_module()
    monkeypatch.setattr(mod.sys, "platform", "win32")

    captured: dict[str, object] = {}

    async def probe() -> str:
        loop = asyncio.get_running_loop()
        captured["loop"] = loop
        captured["selector"] = getattr(loop, "_selector", None)
        return "ok"

    result = mod.run_async_for_psycopg(probe())
    assert result == "ok"
    loop = captured["loop"]
    assert isinstance(loop, asyncio.SelectorEventLoop)
    assert isinstance(captured["selector"], selectors.SelectSelector)
    assert loop.is_closed()


def test_run_async_for_psycopg_uses_default_asyncio_run_on_non_windows(monkeypatch) -> None:
    mod = _load_module()
    monkeypatch.setattr(mod.sys, "platform", "linux")

    captured_kwargs: list[dict[str, object]] = []
    real_run = asyncio.run

    def spy_run(coro, **kwargs):
        captured_kwargs.append(kwargs)
        return real_run(coro, **kwargs)

    monkeypatch.setattr(mod.asyncio, "run", spy_run)

    async def probe() -> str:
        return "linux-ok"

    assert mod.run_async_for_psycopg(probe()) == "linux-ok"
    assert captured_kwargs == [{}]


def test_cli_rejects_missing_or_conflicting_flags(capsys) -> None:
    mod = _load_module()

    with pytest.raises(SystemExit) as missing_exc:
        mod.main([])
    assert missing_exc.value.code == 2
    err = capsys.readouterr().err
    assert "one of the arguments --inspect-only --init-and-verify is required" in err

    with pytest.raises(SystemExit) as conflict_exc:
        mod.main(["--inspect-only", "--init-and-verify"])
    assert conflict_exc.value.code == 2
    err = capsys.readouterr().err
    assert "not allowed with argument" in err


def test_cli_validates_env_vars_without_printing_secrets(monkeypatch, capsys) -> None:
    mod = _load_module()
    monkeypatch.delenv("NEON_DIRECT_URL", raising=False)
    monkeypatch.delenv("NEON_POOLED_URL", raising=False)
    monkeypatch.delenv("DATABASE_URL", raising=False)

    code = mod.main(["--inspect-only"])
    assert code == 2
    out = capsys.readouterr()
    assert "NEON_DIRECT_URL" in out.err

    secret = "super-secret-password-999"
    monkeypatch.setenv("NEON_DIRECT_URL", f"sqlite:///C:/{secret}.db")
    code = mod.main(["--inspect-only"])
    assert code == 2
    out = capsys.readouterr()
    assert secret not in out.out
    assert secret not in out.err

    monkeypatch.setenv(
        "NEON_DIRECT_URL",
        "postgresql://user:directpass@ep-direct.neon.tech/neondb?sslmode=require",
    )
    monkeypatch.setenv("NEON_POOLED_URL", f"mysql://user:{secret}@host/db")
    code = mod.main(["--init-and-verify"])
    assert code == 2
    out = capsys.readouterr()
    assert "NEON_POOLED_URL" in out.err
    assert secret not in out.out
    assert secret not in out.err


def test_inspect_only_is_strictly_read_only(monkeypatch, capsys) -> None:
    mod = _load_module()
    monkeypatch.setenv(
        "NEON_DIRECT_URL",
        "postgresql://user:directpass@ep-direct.neon.tech/neondb?sslmode=require",
    )
    monkeypatch.delenv("NEON_POOLED_URL", raising=False)

    inspected_urls: list[str] = []

    def fake_inspect(sync_url: str) -> dict[str, object]:
        inspected_urls.append(sync_url)
        return {
            "select_1_ok": True,
            "dialect": "postgresql",
            "tables": [],
            "counts": {},
            "alembic_revisions": [],
        }

    def forbid_upgrade(*_args, **_kwargs):
        raise AssertionError("alembic upgrade must NEVER run during --inspect-only")

    async def forbid_crud(*_args, **_kwargs):
        raise AssertionError("CRUD smoke test must NEVER run during --inspect-only")

    monkeypatch.setattr(mod, "inspect_postgres", fake_inspect)
    monkeypatch.setattr(mod.command, "upgrade", forbid_upgrade)
    monkeypatch.setattr(mod, "run_ephemeral_crud_smoke_test", forbid_crud)

    code = mod.main(["--inspect-only"])
    assert code == 0
    assert len(inspected_urls) == 1
    assert "ep-direct.neon.tech" in inspected_urls[0]
    out = capsys.readouterr()
    assert "INSPECTION:" in out.out
    assert "directpass" not in out.out
    assert "directpass" not in out.err


def test_aborts_on_unexpected_tables_unexpected_revisions_or_existing_rows(
    monkeypatch, capsys
) -> None:
    mod = _load_module()
    monkeypatch.setenv(
        "NEON_DIRECT_URL",
        "postgresql://user:directpass@ep-direct.neon.tech/neondb?sslmode=require",
    )
    monkeypatch.setattr(
        mod.command,
        "upgrade",
        lambda *_a, **_k: (_ for _ in ()).throw(AssertionError("must not migrate")),
    )

    # 1. Existing application rows
    monkeypatch.setattr(
        mod,
        "inspect_postgres",
        lambda _url: {
            "select_1_ok": True,
            "dialect": "postgresql",
            "tables": ["alembic_version", "users"],
            "counts": {"alembic_version": 1, "users": 3},
            "alembic_revisions": ["0001_initial_schema"],
        },
    )
    assert mod.main(["--init-and-verify"]) == 1
    assert "STOP: Existing application records found" in capsys.readouterr().err

    # 2. Unexpected tables
    monkeypatch.setattr(
        mod,
        "inspect_postgres",
        lambda _url: {
            "select_1_ok": True,
            "dialect": "postgresql",
            "tables": ["mystery_table"],
            "counts": {"mystery_table": 0},
            "alembic_revisions": [],
        },
    )
    assert mod.main(["--init-and-verify"]) == 1
    assert "STOP: Unexpected tables found" in capsys.readouterr().err

    # 3. Unexpected Alembic revision
    monkeypatch.setattr(
        mod,
        "inspect_postgres",
        lambda _url: {
            "select_1_ok": True,
            "dialect": "postgresql",
            "tables": ["alembic_version", "users"],
            "counts": {"alembic_version": 1, "users": 0},
            "alembic_revisions": ["9999_unknown_rev"],
        },
    )
    assert mod.main(["--init-and-verify"]) == 1
    assert "STOP: Unexpected Alembic revision" in capsys.readouterr().err


def test_inspect_postgres_reads_tables_counts_and_alembic_without_modifying_db(
    tmp_path: Path,
) -> None:
    mod = _load_module()
    db_file = tmp_path / "readonly_check.db"
    sync_url = f"sqlite:///{db_file.as_posix()}"

    engine = create_engine(sync_url, future=True)
    with engine.begin() as conn:
        conn.execute(text("CREATE TABLE alembic_version (version_num VARCHAR(32) NOT NULL)"))
        conn.execute(text("INSERT INTO alembic_version VALUES ('0001_initial_schema')"))
        conn.execute(text("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)"))
        conn.execute(text("INSERT INTO users (name) VALUES ('alice')"))
    engine.dispose()

    size_before = db_file.stat().st_size
    result = mod.inspect_postgres(sync_url)
    size_after = db_file.stat().st_size

    assert result["select_1_ok"] is True
    assert result["tables"] == ["alembic_version", "users"]
    assert result["counts"] == {"alembic_version": 1, "users": 1}
    assert result["alembic_revisions"] == ["0001_initial_schema"]
    assert size_before == size_after


def test_init_and_verify_initializes_empty_db_and_runs_crud(monkeypatch, capsys) -> None:
    mod = _load_module()
    monkeypatch.setenv(
        "NEON_DIRECT_URL",
        "postgresql://user:directpass@ep-direct.neon.tech/neondb?sslmode=require",
    )
    monkeypatch.setenv(
        "NEON_POOLED_URL",
        "postgresql://user:pooledpass@ep-direct-pooler.neon.tech/neondb?sslmode=require",
    )

    inspect_calls = {"count": 0}
    upgraded_urls: list[str] = []
    crud_urls: list[str] = []

    def fake_inspect(_sync_url: str) -> dict[str, object]:
        inspect_calls["count"] += 1
        if inspect_calls["count"] == 1:
            return {
                "select_1_ok": True,
                "dialect": "postgresql",
                "tables": [],
                "counts": {},
                "alembic_revisions": [],
            }
        all_tables = sorted(mod.REQUIRED_TABLES | {"alembic_version"})
        return {
            "select_1_ok": True,
            "dialect": "postgresql",
            "tables": all_tables,
            "counts": {t: (1 if t == "alembic_version" else 0) for t in all_tables},
            "alembic_revisions": ["0001_initial_schema"],
        }

    def fake_upgrade(cfg, rev: str) -> None:
        assert rev == "head"
        upgraded_urls.append(cfg.get_main_option("sqlalchemy.url") or "")

    async def fake_crud(async_url: str) -> dict[str, object]:
        crud_urls.append(async_url)
        return {
            "dialect": "postgresql",
            "select_1_ok": True,
            "read_back_ok": True,
            "cascade_cleanup_ok": True,
            "crud_and_cascade_cleanup_ok": True,
        }

    monkeypatch.setattr(mod, "inspect_postgres", fake_inspect)
    monkeypatch.setattr(mod.command, "upgrade", fake_upgrade)
    monkeypatch.setattr(mod, "run_ephemeral_crud_smoke_test", fake_crud)

    code = mod.main(["--init-and-verify"])
    assert code == 0
    assert inspect_calls["count"] == 2
    assert len(upgraded_urls) == 1 and "ep-direct.neon.tech" in upgraded_urls[0]
    assert len(crud_urls) == 1 and "ep-direct-pooler.neon.tech" in crud_urls[0]
    out = capsys.readouterr()
    assert "AFTER_MIGRATION:" in out.out
    assert "CRUD_SMOKE_TEST:" in out.out
    assert "directpass" not in out.out
    assert "pooledpass" not in out.out


def test_init_and_verify_resumes_cleanly_when_expected_schema_already_exists(
    monkeypatch, capsys
) -> None:
    mod = _load_module()
    monkeypatch.setenv(
        "NEON_DIRECT_URL",
        "postgresql://user:directpass@ep-direct.neon.tech/neondb?sslmode=require",
    )
    monkeypatch.setenv(
        "NEON_POOLED_URL",
        "postgresql://user:pooledpass@ep-direct-pooler.neon.tech/neondb?sslmode=require",
    )

    all_tables = sorted(mod.REQUIRED_TABLES | {"alembic_version"})

    monkeypatch.setattr(
        mod,
        "inspect_postgres",
        lambda _url: {
            "select_1_ok": True,
            "dialect": "postgresql",
            "tables": all_tables,
            "counts": {t: (1 if t == "alembic_version" else 0) for t in all_tables},
            "alembic_revisions": ["0001_initial_schema"],
        },
    )
    monkeypatch.setattr(
        mod.command,
        "upgrade",
        lambda *_a, **_k: (_ for _ in ()).throw(
            AssertionError("upgrade should be skipped when already at head with all 9 tables")
        ),
    )

    crud_called_with: list[str] = []

    async def fake_crud(async_url: str) -> dict[str, object]:
        crud_called_with.append(async_url)
        return {
            "dialect": "postgresql",
            "select_1_ok": True,
            "read_back_ok": True,
            "cascade_cleanup_ok": True,
            "crud_and_cascade_cleanup_ok": True,
        }

    monkeypatch.setattr(mod, "run_ephemeral_crud_smoke_test", fake_crud)

    code = mod.main(["--init-and-verify"])
    assert code == 0
    assert len(crud_called_with) == 1
    assert "ep-direct-pooler.neon.tech" in crud_called_with[0]
    out = capsys.readouterr()
    assert "SCHEMA_STATUS: Expected schema already initialized at Alembic head" in out.out
    assert "CRUD_SMOKE_TEST:" in out.out


async def test_crud_smoke_test_cleans_up_records_even_on_failure(tmp_path: Path) -> None:
    mod = _load_module()
    db_file = tmp_path / "crud_cleanup.db"
    sync_url = f"sqlite:///{db_file.as_posix()}"
    async_url = f"sqlite+aiosqlite:///{db_file.as_posix()}"

    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", sync_url)
    command.upgrade(cfg, "head")

    # Happy path first
    res = await mod.run_ephemeral_crud_smoke_test(async_url)
    assert res["select_1_ok"] is True
    assert res["read_back_ok"] is True
    assert res["cascade_cleanup_ok"] is True
    assert res["crud_and_cascade_cleanup_ok"] is True

    # Failure mid-test after inserting rows: cleanup MUST still remove everything
    def boom() -> None:
        raise RuntimeError("simulated mid-test verification failure")

    with pytest.raises(RuntimeError, match="simulated mid-test verification failure"):
        await mod.run_ephemeral_crud_smoke_test(async_url, _after_insert_hook=boom)

    inspection = mod.inspect_postgres(sync_url)
    app_counts = {
        k: v
        for k, v in inspection["counts"].items()  # type: ignore[union-attr]
        if k != "alembic_version"
    }
    assert all(count == 0 for count in app_counts.values()), app_counts
