"""SQLite connection and schema migration helpers for the reference API."""

from __future__ import annotations

import os
import sqlite3
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

SCHEMA_VERSION = 2
SERVER_DIR = Path(__file__).resolve().parent
DEFAULT_DATABASE = SERVER_DIR / "city_quest.db"


def database_path_from_env() -> Path:
    raw = os.getenv("DATABASE_URL") or os.getenv("QUEST_DATABASE_URL")
    if not raw:
        return DEFAULT_DATABASE
    if raw.startswith("sqlite:///"):
        # sqlite:///relative.db leaves "relative.db"; sqlite:////abs/db leaves "/abs/db".
        raw_path = raw.removeprefix("sqlite:///")
    elif raw.startswith("sqlite://"):
        raise ValueError("DATABASE_URL must use sqlite:///path form")
    else:
        raw_path = raw
    path = Path(raw_path).expanduser()
    if not path.is_absolute():
        path = SERVER_DIR / path
    return path


def connect_database(path: str | Path) -> sqlite3.Connection:
    db_path = Path(path)
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(db_path, isolation_level=None, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    # SQLite foreign keys are connection-local and therefore must be enabled here,
    # for every connection, not only during migration.
    conn.execute("PRAGMA foreign_keys = ON")
    return conn


@contextmanager
def transaction(conn: sqlite3.Connection, *, immediate: bool = False) -> Iterator[None]:
    conn.execute("BEGIN IMMEDIATE" if immediate else "BEGIN")
    try:
        yield
    except Exception:
        conn.rollback()
        raise
    else:
        conn.commit()


def _create_seed_state_schema(conn: sqlite3.Connection) -> None:
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS seed_state (
            seed_key TEXT PRIMARY KEY,
            seeded_at TEXT NOT NULL
        )
        """
    )


def _create_current_schema(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY,
            login TEXT NOT NULL UNIQUE,
            password_hash TEXT NOT NULL,
            created_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS sessions (
            token_hash TEXT PRIMARY KEY,
            user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            created_at TEXT NOT NULL,
            expires_at REAL NOT NULL,
            revoked_at TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);

        CREATE TABLE IF NOT EXISTS routes (
            id TEXT PRIMARY KEY,
            owner_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            district TEXT NOT NULL,
            difficulty TEXT NOT NULL CHECK (difficulty IN ('easy', 'medium', 'hard')),
            estimated_minutes INTEGER CHECK (estimated_minutes IS NULL OR estimated_minutes > 0),
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            line_geojson TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_routes_owner_sort ON routes(owner_id, created_at, id);

        CREATE TABLE IF NOT EXISTS checkpoints (
            route_id TEXT NOT NULL REFERENCES routes(id) ON DELETE CASCADE,
            id TEXT NOT NULL,
            title TEXT NOT NULL,
            hint TEXT NOT NULL,
            position INTEGER NOT NULL CHECK (position > 0),
            latitude REAL,
            longitude REAL,
            PRIMARY KEY (route_id, id),
            UNIQUE (route_id, position)
        );

        CREATE TABLE IF NOT EXISTS progress (
            user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            route_id TEXT NOT NULL REFERENCES routes(id) ON DELETE CASCADE,
            checkpoint_id TEXT NOT NULL,
            completed_at TEXT NOT NULL,
            PRIMARY KEY (user_id, route_id, checkpoint_id),
            FOREIGN KEY (route_id, checkpoint_id)
                REFERENCES checkpoints(route_id, id) ON DELETE CASCADE
        );
        CREATE INDEX IF NOT EXISTS idx_progress_user_route ON progress(user_id, route_id);
        """
    )
    _create_seed_state_schema(conn)


def create_legacy_v1_schema(conn: sqlite3.Connection) -> None:
    """Create the previous schema revision used by migration tests.

    v1 had the same ownership/progress tables but no ``routes.updated_at``.
    It is intentionally kept in code so the v1→v2 migration is reproducible.
    """
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY,
            login TEXT NOT NULL UNIQUE,
            password_hash TEXT NOT NULL,
            created_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS sessions (
            token_hash TEXT PRIMARY KEY,
            user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            created_at TEXT NOT NULL,
            expires_at REAL NOT NULL,
            revoked_at TEXT
        );
        CREATE TABLE IF NOT EXISTS routes (
            id TEXT PRIMARY KEY,
            owner_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            district TEXT NOT NULL,
            difficulty TEXT NOT NULL CHECK (difficulty IN ('easy', 'medium', 'hard')),
            estimated_minutes INTEGER CHECK (estimated_minutes IS NULL OR estimated_minutes > 0),
            created_at TEXT NOT NULL,
            line_geojson TEXT
        );
        CREATE TABLE IF NOT EXISTS checkpoints (
            route_id TEXT NOT NULL REFERENCES routes(id) ON DELETE CASCADE,
            id TEXT NOT NULL,
            title TEXT NOT NULL,
            hint TEXT NOT NULL,
            position INTEGER NOT NULL CHECK (position > 0),
            latitude REAL,
            longitude REAL,
            PRIMARY KEY (route_id, id),
            UNIQUE (route_id, position)
        );
        CREATE TABLE IF NOT EXISTS progress (
            user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            route_id TEXT NOT NULL REFERENCES routes(id) ON DELETE CASCADE,
            checkpoint_id TEXT NOT NULL,
            completed_at TEXT NOT NULL,
            PRIMARY KEY (user_id, route_id, checkpoint_id),
            FOREIGN KEY (route_id, checkpoint_id)
                REFERENCES checkpoints(route_id, id) ON DELETE CASCADE
        );
        """
    )
    conn.execute(f"PRAGMA user_version = 1")


def _migrate_v1_routes_table(conn: sqlite3.Connection) -> None:
    """Rebuild a v1 routes table as v2 and backfill updated_at."""
    conn.execute("DROP TABLE IF EXISTS routes_v2_migration")
    conn.execute(
        """
        CREATE TABLE routes_v2_migration (
            id TEXT PRIMARY KEY,
            owner_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            district TEXT NOT NULL,
            difficulty TEXT NOT NULL CHECK (difficulty IN ('easy', 'medium', 'hard')),
            estimated_minutes INTEGER CHECK (estimated_minutes IS NULL OR estimated_minutes > 0),
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            line_geojson TEXT
        )
        """
    )
    conn.execute(
        """
        INSERT INTO routes_v2_migration(
            id, owner_id, title, district, difficulty, estimated_minutes,
            created_at, updated_at, line_geojson
        )
        SELECT id, owner_id, title, district, difficulty, estimated_minutes,
               created_at, created_at, line_geojson
        FROM routes
        """
    )
    conn.execute("DROP TABLE routes")
    conn.execute("ALTER TABLE routes_v2_migration RENAME TO routes")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_routes_owner_sort ON routes(owner_id, created_at, id)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_progress_user_route ON progress(user_id, route_id)")
    _create_seed_state_schema(conn)


def migrate_database(path: str | Path) -> None:
    """Create a current database or upgrade v1 to v2 in place.

    v1→v2 adds ``routes.updated_at`` and backfills it from ``created_at``.
    The migration never rewrites primary keys; route, user and checkpoint IDs stay intact.
    """
    with connect_database(path) as conn:
        version = int(conn.execute("PRAGMA user_version").fetchone()[0])
        if version == 0:
            tables = {
                row[0]
                for row in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table'").fetchall()
            }
            columns = (
                {row[1] for row in conn.execute("PRAGMA table_info(routes)").fetchall()}
                if "routes" in tables
                else set()
            )
            if "routes" in tables and "updated_at" not in columns:
                # Some exported v1 files never had user_version stamped. Detect their
                # shape instead of mistakenly treating them as an empty database.
                conn.execute("PRAGMA foreign_keys = OFF")
                try:
                    with transaction(conn, immediate=True):
                        _migrate_v1_routes_table(conn)
                        conn.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")
                finally:
                    conn.execute("PRAGMA foreign_keys = ON")
                violations = conn.execute("PRAGMA foreign_key_check").fetchall()
                if violations:
                    raise RuntimeError(f"Migration produced foreign key violations: {violations}")
                return
            with transaction(conn, immediate=True):
                _create_current_schema(conn)
                conn.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")
            return
        if version == 1:
            # Rebuild routes rather than using a nullable ALTER TABLE column. SQLite
            # foreign key enforcement is connection-local and cannot be changed inside
            # a transaction, so it is disabled only around this explicit migration.
            conn.execute("PRAGMA foreign_keys = OFF")
            try:
                with transaction(conn, immediate=True):
                    _migrate_v1_routes_table(conn)
                    conn.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")
            finally:
                conn.execute("PRAGMA foreign_keys = ON")
            violations = conn.execute("PRAGMA foreign_key_check").fetchall()
            if violations:
                raise RuntimeError(f"Migration produced foreign key violations: {violations}")
            return
        if version != SCHEMA_VERSION:
            raise RuntimeError(f"Unsupported database schema version {version}")


def foreign_keys_enabled(path: str | Path) -> bool:
    with connect_database(path) as conn:
        return bool(conn.execute("PRAGMA foreign_keys").fetchone()[0])
