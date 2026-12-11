"""Persistence, migration, seed repeatability and FK enforcement tests."""

import sqlite3

from app import create_app
from conftest import auth, login
from db import connect_database, create_legacy_v1_schema, foreign_keys_enabled, migrate_database
from fastapi.testclient import TestClient


def counts(db_path):
    conn = connect_database(db_path)
    try:
        return {
            table: conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]
            for table in ("users", "routes", "checkpoints", "progress", "sessions")
        }
    finally:
        conn.close()


def test_restart_preserves_routes_progress_and_live_tokens(server, tmp_path):
    app, db_path = server
    with TestClient(app) as client:
        token = login(client)
        marked = client.put("/api/v1/routes/market-secrets/progress/market-gate", headers=auth(token))
        assert marked.status_code == 200

    # A new FastAPI object over the same SQLite file simulates a process restart.
    restarted = create_app(database_path=db_path, token_ttl_seconds=3600)
    with TestClient(restarted) as client2:
        resumed = client2.get("/api/v1/routes/market-secrets/progress", headers=auth(token))
        assert resumed.status_code == 200
        assert resumed.json()["completed_checkpoint_ids"] == ["market-gate"]
        check = client2.get("/api/v1/session", headers=auth(token))
        assert check.status_code == 200
        assert check.json()["user_id"] == "walker-one"


def test_repeatable_seed_does_not_duplicate_or_overwrite(server):
    app, db_path = server
    before = counts(db_path)
    create_app(database_path=db_path, token_ttl_seconds=3600)
    after = counts(db_path)
    assert after == before
    assert before["users"] == 2
    assert before["routes"] == 6
    assert before["checkpoints"] == 8

    conn = connect_database(db_path)
    try:
        q01 = conn.execute(
            "SELECT COUNT(*) FROM checkpoints WHERE route_id = 'market-secrets'"
        ).fetchone()[0]
        positions = conn.execute(
            "SELECT position FROM checkpoints WHERE route_id = 'market-secrets' ORDER BY position"
        ).fetchall()
    finally:
        conn.close()
    assert q01 == 2
    assert [row[0] for row in positions] == [1, 2]


def test_foreign_keys_are_enabled_per_connection_and_delete_cascades(server):
    app, db_path = server
    assert foreign_keys_enabled(db_path)

    conn = connect_database(db_path)
    try:
        # FK is on for this independent connection too; an orphan progress row is rejected.
        try:
            conn.execute(
                "INSERT INTO progress(user_id, route_id, checkpoint_id, completed_at) VALUES (1, 'missing', 'missing', 'now')"
            )
            conn.commit()
        except sqlite3.IntegrityError:
            conn.rollback()
        else:
            raise AssertionError("orphan progress row was accepted")
    finally:
        conn.close()

    with TestClient(app) as client:
        token = login(client)
        assert client.put("/api/v1/routes/market-secrets/progress/market-gate", headers=auth(token)).status_code == 200
        assert client.delete("/api/v1/routes/market-secrets", headers=auth(token)).status_code == 204

    conn = connect_database(db_path)
    try:
        checkpoints = conn.execute(
            "SELECT COUNT(*) FROM checkpoints WHERE route_id = 'market-secrets'"
        ).fetchone()[0]
        progress = conn.execute(
            "SELECT COUNT(*) FROM progress WHERE route_id = 'market-secrets'"
        ).fetchone()[0]
    finally:
        conn.close()
    assert checkpoints == 0
    assert progress == 0


def test_v1_to_v2_migration_preserves_ids_and_backfills_updated_at(tmp_path):
    db_path = tmp_path / "legacy.db"
    conn = connect_database(db_path)
    try:
        create_legacy_v1_schema(conn)
        conn.execute(
            "INSERT INTO users(id, login, password_hash, created_at) VALUES (7, 'legacy-user', 'x', '2023-01-01T00:00:00Z')"
        )
        conn.execute(
            """
            INSERT INTO routes(id, owner_id, title, district, difficulty, estimated_minutes, created_at, line_geojson)
            VALUES ('legacy-route', 7, 'Legacy', 'Old town', 'easy', NULL, '2023-02-03T04:05:06Z', NULL)
            """
        )
        conn.execute(
            """
            INSERT INTO checkpoints(route_id, id, title, hint, position, latitude, longitude)
            VALUES ('legacy-route', 'legacy-point', 'Point', 'Hint', 1, 1.5, 2.5)
            """
        )
        conn.commit()
    finally:
        conn.close()

    migrate_database(db_path)

    conn = connect_database(db_path)
    try:
        version = conn.execute("PRAGMA user_version").fetchone()[0]
        row = conn.execute(
            "SELECT id, owner_id, updated_at FROM routes WHERE id = 'legacy-route'"
        ).fetchone()
        checkpoint = conn.execute(
            "SELECT id FROM checkpoints WHERE route_id = 'legacy-route'"
        ).fetchone()
    finally:
        conn.close()

    assert version == 2
    assert row["id"] == "legacy-route"
    assert row["owner_id"] == 7
    assert row["updated_at"] == "2023-02-03T04:05:06Z"
    assert checkpoint["id"] == "legacy-point"

    # The migrated schema accepts new records in the current v2 shape.
    conn = connect_database(db_path)
    try:
        conn.execute(
            """
            INSERT INTO routes(id, owner_id, title, district, difficulty, estimated_minutes, created_at, updated_at, line_geojson)
            VALUES ('post-migration', 7, 'New', 'New district', 'easy', NULL, '2024-01-01T00:00:00Z', '2024-01-01T00:00:00Z', NULL)
            """
        )
        conn.commit()
        created = conn.execute("SELECT id, updated_at FROM routes WHERE id = 'post-migration'").fetchone()
    finally:
        conn.close()
    assert created["id"] == "post-migration"
    assert created["updated_at"] == "2024-01-01T00:00:00Z"


def test_v1_database_becomes_usable_after_migration_and_seeding(tmp_path):
    db_path = tmp_path / "legacy-boot.db"
    conn = connect_database(db_path)
    try:
        create_legacy_v1_schema(conn)
        conn.execute(
            "INSERT INTO users(id, login, password_hash, created_at) VALUES (1, 'walker-one', 'locked', '2023-01-01T00:00:00Z')"
        )
        conn.execute(
            """
            INSERT INTO routes(id, owner_id, title, district, difficulty, estimated_minutes, created_at, line_geojson)
            VALUES ('legacy-owned', 1, 'Legacy owned', 'Old town', 'easy', NULL, '2023-02-03T04:05:06Z', NULL)
            """
        )
        conn.commit()
    finally:
        conn.close()

    # walker-one already exists, so its password is not needed; walker-two is seeded from env.
    app = create_app(database_path=db_path, token_ttl_seconds=3600)
    with TestClient(app) as client:
        token = login(client, "walker-two", "two-test-password")
        assert client.get("/api/v1/routes", headers=auth(token)).status_code == 200


def test_unstamped_legacy_v1_shape_is_detected_and_migrated(tmp_path):
    db_path = tmp_path / "unstamped-legacy.db"
    conn = connect_database(db_path)
    try:
        create_legacy_v1_schema(conn)
        conn.execute("PRAGMA user_version = 0")
        conn.execute(
            "INSERT INTO users(id, login, password_hash, created_at) VALUES (1, 'u', 'x', 'created')"
        )
        conn.execute(
            """
            INSERT INTO routes(id, owner_id, title, district, difficulty, created_at)
            VALUES ('unstamped-route', 1, 'T', 'D', 'easy', 'legacy-created')
            """
        )
        conn.commit()
    finally:
        conn.close()

    migrate_database(db_path)

    conn = connect_database(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == 2
        row = conn.execute("SELECT id, updated_at FROM routes WHERE id = 'unstamped-route'").fetchone()
    finally:
        conn.close()
    assert row["updated_at"] == "legacy-created"


def test_deleted_seed_route_is_not_resurrected_on_restart(server):
    app, db_path = server
    with TestClient(app) as client:
        token = login(client)
        assert client.delete("/api/v1/routes/courtyard-signs", headers=auth(token)).status_code == 204

    restarted = create_app(database_path=db_path, token_ttl_seconds=3600)
    with TestClient(restarted) as client2:
        token = login(client2)
        missing = client2.get("/api/v1/routes/courtyard-signs", headers=auth(token))
        remaining = client2.get("/api/v1/routes", headers=auth(token), params={"limit": 20})
    assert missing.status_code == 404
    assert "courtyard-signs" not in {item["id"] for item in remaining.json()["items"]}
