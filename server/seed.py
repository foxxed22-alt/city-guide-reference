"""Repeatable demo seed data for the city walking-guide reference server."""

from __future__ import annotations

import json
import sqlite3
from datetime import datetime, timezone

from security import hash_password

SEED_USERS = (
    (1, "walker-one", "QUEST_WALKER_ONE_PASSWORD"),
    (2, "walker-two", "QUEST_WALKER_TWO_PASSWORD"),
)

# Account 1 intentionally keeps the original visible catalog order:
# courtyard (empty), Q01 market (two ordered checkpoints), tram.
ROUTES = (
    # id, owner, title, district, difficulty, minutes, created_at, line
    ("courtyard-signs", 1, "Знаки старых дворов", "Дворы у канала", "easy", None, "2024-01-01T09:00:00Z", None),
    ("market-secrets", 1, "Секреты старого рынка", "Торговые ряды", "medium", 25, "2024-01-01T09:01:00Z", [[30.32980, 59.93120], [30.33110, 59.93170], [30.33240, 59.93220]]),
    ("tram-trail", 1, "Тропа старого трамвая", "Трамвайное депо", "medium", 40, "2024-01-01T09:02:00Z", [[30.35600, 59.91800], [30.35920, 59.91920], [30.36200, 59.92050]]),
    ("river-letters", 2, "Названия над рекой", "Набережная", "easy", 30, "2024-01-01T09:03:00Z", [[30.542, 50.471], [30.546, 50.474]]),
    ("north-lookouts", 2, "Смотровые точки северных холмов", "Северный склон", "hard", 45, "2024-01-01T09:04:00Z", [[30.501, 50.481], [30.508, 50.486]]),
    ("arcade-passages", 2, "Пассажи и внутренние дворики", "Торговые ряды", "medium", 20, "2024-01-01T09:05:00Z", None),
)

CHECKPOINTS = (
    # route, id, title, hint, position, latitude, longitude
    ("market-secrets", "market-gate", "Ворота старого рынка", "Найдите вывеску крытой торговой галереи у главного входа.", 1, 59.93120, 30.32980),
    ("market-secrets", "market-rows", "Старые торговые ряды", "Сравните вывески над арками торговых рядов.", 2, 59.93220, 30.33240),
    ("tram-trail", "tram-depot", "Старое депо", "Осмотрите ворота депо и найдите номер первой линии.", 1, 59.91800, 30.35600),
    ("tram-trail", "tram-clock", "Часы у конечной остановки", "Сверьте время на часах над павильоном конечной остановки.", 2, 59.92050, 30.36200),
    ("river-letters", "river-steps", "Гранитные ступени", "Прочитайте высеченное название пристани.", 1, 50.471, 30.542),
    ("river-letters", "river-bridge", "Старый мост", "Найдите год реконструкции на опоре.", 2, 50.474, 30.546),
    ("north-lookouts", "north-oak", "Дуб у обрыва", "Определите сторону города, открывающуюся первой.", 1, 50.481, 30.501),
    ("north-lookouts", "north-cross", "Каменный крест", "Найдите инициалы на постаменте.", 2, 50.486, 30.508),
)


def seed_demo_data(conn: sqlite3.Connection, passwords: dict[str, str | None]) -> None:
    """Insert demo users/routes once per account, transactionally.

    ``seed_state`` is the important guard: seed reruns are idempotent, but routes
    deliberately deleted through the API must not reappear on the next API restart.
    Existing rows are never overwritten. Password env vars are required only when a
    missing seed user has to be created during that account's first initialization.
    """
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS seed_state (
            seed_key TEXT PRIMARY KEY,
            seeded_at TEXT NOT NULL
        )
        """
    )

    def initialized(login: str) -> bool:
        return conn.execute(
            "SELECT 1 FROM seed_state WHERE seed_key = ?",
            (f"demo:{login}",),
        ).fetchone() is not None

    user_ids: dict[int, int] = {}
    preexisting_users: set[int] = set()
    for user_id, login, env_name in SEED_USERS:
        exists = conn.execute("SELECT id FROM users WHERE login = ?", (login,)).fetchone()
        if exists is not None:
            user_ids[user_id] = int(exists["id"])
            preexisting_users.add(user_id)
            continue
        if initialized(login):
            # The account was initialized before and then removed deliberately outside
            # the API. Initialization markers intentionally do not resurrect data.
            continue
        password = passwords.get(env_name)
        if not password:
            raise RuntimeError(
                f"Cannot seed user {login}: set environment variable {env_name}"
            )
        try:
            conn.execute(
                "INSERT INTO users(id, login, password_hash, created_at) VALUES (?, ?, ?, ?)",
                (user_id, login, hash_password(password), "2024-01-01T08:00:00Z"),
            )
        except sqlite3.IntegrityError:
            # A pre-existing database may already use the deterministic demo id
            # for another login. Login remains the stable natural key in that case.
            conn.execute(
                "INSERT INTO users(login, password_hash, created_at) VALUES (?, ?, ?)",
                (login, hash_password(password), "2024-01-01T08:00:00Z"),
            )
        row = conn.execute("SELECT id FROM users WHERE login = ?", (login,)).fetchone()
        user_ids[user_id] = int(row["id"])

    routes_by_owner: dict[int, list[tuple]] = {1: [], 2: []}
    for route in ROUTES:
        routes_by_owner[route[1]].append(route)
    checkpoints_by_route: dict[str, list[tuple]] = {}
    for checkpoint in CHECKPOINTS:
        checkpoints_by_route.setdefault(checkpoint[0], []).append(checkpoint)

    for user_key, login, _env_name in SEED_USERS:
        if initialized(login) or user_key not in user_ids:
            continue
        owner_id = user_ids[user_key]
        for route_id, _owner_key, title, district, difficulty, minutes, created_at, line in routes_by_owner[user_key]:
            actual = conn.execute("SELECT owner_id FROM routes WHERE id = ?", (route_id,)).fetchone()
            if user_key not in preexisting_users:
                conn.execute(
                    """
                    INSERT OR IGNORE INTO routes(
                        id, owner_id, title, district, difficulty, estimated_minutes,
                        created_at, updated_at, line_geojson
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        route_id,
                        owner_id,
                        title,
                        district,
                        difficulty,
                        minutes,
                        created_at,
                        created_at,
                        json.dumps(line, ensure_ascii=False) if line else None,
                    ),
                )
                actual = conn.execute("SELECT owner_id FROM routes WHERE id = ?", (route_id,)).fetchone()
            elif actual is None:
                # The user existed before initialization marking was introduced. A missing
                # seed route is indistinguishable from a deliberately deleted one, so it is
                # not resurrected even during this one-time marker upgrade.
                continue
            if actual is None or int(actual["owner_id"]) != owner_id:
                # Never attach demo checkpoints to a colliding user-created route.
                continue
            # Checkpoints cannot be deleted through the public API. Therefore it is safe
            # to backfill a missing ordered point (notably Q01 market-rows) even for a
            # pre-existing route, while the route itself is never restored.
            for _route_id, checkpoint_id, cp_title, hint, position, latitude, longitude in checkpoints_by_route.get(route_id, []):
                conn.execute(
                    """
                    INSERT OR IGNORE INTO checkpoints(
                        route_id, id, title, hint, position, latitude, longitude
                    ) VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    (route_id, checkpoint_id, cp_title, hint, position, latitude, longitude),
                )
        conn.execute(
            "INSERT INTO seed_state(seed_key, seeded_at) VALUES (?, ?)",
            (f"demo:{login}", datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")),
        )
