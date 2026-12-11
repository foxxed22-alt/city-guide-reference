"""Reference FastAPI backend for the city walking-guide mobile app.

The public HTTP contract intentionally matches the Flutter client in
``lib/data/quest_api.dart`` while persistence, ownership, hashing, token expiry,
checkpoint ordering and migrations are implemented against SQLite.
"""

from __future__ import annotations

import json
import re
import sqlite3
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Annotated, Literal

from fastapi import Depends, FastAPI, Header, Query, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from pydantic import BaseModel, BeforeValidator, field_validator

from db import connect_database, database_path_from_env, migrate_database, transaction
from security import new_token, token_digest, verify_password
from seed import seed_demo_data


class ApiError(Exception):
    def __init__(self, status_code: int, code: str, message: str, details: dict | None = None):
        super().__init__(message)
        self.status_code = status_code
        self.code = code
        self.message = message
        self.details = details or {}


class FieldValidationError(Exception):
    def __init__(self, field: str, message: str):
        super().__init__(message)
        self.field = field
        self.message = message


class SessionCreate(BaseModel):
    username: str
    password: str


class SessionTokenOut(BaseModel):
    user_id: str
    access_token: str
    expires_in: int


class SessionCheckOut(BaseModel):
    user_id: str
    expires_in: int


Difficulty = Literal["easy", "medium", "hard"]


def reject_explicit_null(value):
    if value is None:
        raise ValueError("null is not allowed for this field")
    return value


PatchText = Annotated[str | None, BeforeValidator(reject_explicit_null)]


class RouteCreate(BaseModel):
    title: str
    district: str
    difficulty: Difficulty
    estimated_minutes: int | None = None

    @field_validator("title", "district")
    @classmethod
    def strip_required(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("must not be blank")
        return value

    @field_validator("estimated_minutes")
    @classmethod
    def positive_minutes(cls, value: int | None) -> int | None:
        if value is not None and value <= 0:
            raise ValueError("estimated_minutes must be positive or null")
        return value


class RoutePatch(BaseModel):
    title: PatchText = None
    district: PatchText = None
    difficulty: Annotated[Difficulty | None, BeforeValidator(reject_explicit_null)] = None
    estimated_minutes: int | None = None

    @field_validator("title", "district")
    @classmethod
    def strip_optional(cls, value: str | None) -> str | None:
        if value is None:
            return None
        value = value.strip()
        if not value:
            raise ValueError("must not be blank")
        return value

    @field_validator("estimated_minutes")
    @classmethod
    def positive_minutes(cls, value: int | None) -> int | None:
        if value is not None and value <= 0:
            raise ValueError("estimated_minutes must be positive or null")
        return value


class RouteSummaryOut(BaseModel):
    id: str
    title: str
    district: str
    difficulty: Difficulty
    estimated_minutes: int | None


class CheckpointOut(BaseModel):
    id: str
    title: str
    hint: str
    position: int


class RouteOut(RouteSummaryOut):
    checkpoints: list[CheckpointOut]


class RoutePageOut(BaseModel):
    items: list[RouteSummaryOut]
    next_offset: int | None


class ProgressOut(BaseModel):
    route_id: str
    completed_checkpoint_ids: list[str]
    completed_count: int
    total_count: int
    next_checkpoint_id: str | None
    updated_at: str | None


class SnapshotOut(BaseModel):
    route: RouteOut
    progress: ProgressOut


class GeoJsonFeatureOut(BaseModel):
    type: Literal["Feature"]
    id: str
    properties: dict
    geometry: dict


class MapOut(BaseModel):
    type: Literal["FeatureCollection"]
    features: list[GeoJsonFeatureOut]


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def get_db(request: Request) -> sqlite3.Connection:
    conn = connect_database(request.app.state.database_path)
    try:
        yield conn
    finally:
        conn.close()


def bearer_token(authorization: str | None) -> str:
    if not authorization:
        raise ApiError(401, "invalid_token", "Нужен действительный Bearer-токен учебной сессии")
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token.strip():
        raise ApiError(401, "invalid_token", "Нужен действительный Bearer-токен учебной сессии")
    return token.strip()


def require_session(
    conn: sqlite3.Connection = Depends(get_db),
    authorization: str | None = Header(default=None),
) -> sqlite3.Row:
    token = bearer_token(authorization)
    digest = token_digest(token)
    row = conn.execute(
        """
        SELECT s.token_hash, s.expires_at, u.id AS user_pk, u.login
        FROM sessions s JOIN users u ON u.id = s.user_id
        WHERE s.token_hash = ? AND s.revoked_at IS NULL
        """,
        (digest,),
    ).fetchone()
    now = time.time()
    if row is None or float(row["expires_at"]) <= now:
        if row is not None:
            conn.execute(
                "UPDATE sessions SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL",
                (utc_now(), digest),
            )
        raise ApiError(401, "invalid_token", "Нужен действительный Bearer-токен учебной сессии")
    return row


def checkpoint_rows(conn: sqlite3.Connection, route_id: str) -> list[sqlite3.Row]:
    return conn.execute(
        """
        SELECT id, title, hint, position, latitude, longitude
        FROM checkpoints WHERE route_id = ? ORDER BY position ASC, id ASC
        """,
        (route_id,),
    ).fetchall()


def checkpoint_payload(row: sqlite3.Row) -> dict:
    return {
        "id": row["id"],
        "title": row["title"],
        "hint": row["hint"],
        "position": row["position"],
    }


def route_summary(row: sqlite3.Row) -> dict:
    return {
        "id": row["id"],
        "title": row["title"],
        "district": row["district"],
        "difficulty": row["difficulty"],
        "estimated_minutes": row["estimated_minutes"],
    }


def route_payload(conn: sqlite3.Connection, row: sqlite3.Row) -> dict:
    data = route_summary(row)
    data["checkpoints"] = [checkpoint_payload(cp) for cp in checkpoint_rows(conn, row["id"])]
    return data


def owner_route(conn: sqlite3.Connection, route_id: str, user_pk: int) -> sqlite3.Row:
    row = conn.execute(
        "SELECT * FROM routes WHERE id = ? AND owner_id = ?",
        (route_id, user_pk),
    ).fetchone()
    if row is None:
        raise ApiError(404, "route_not_found", f"Маршрут {route_id!r} не найден")
    return row


def validate_hard_rule(difficulty: str, minutes: int | None) -> None:
    if difficulty == "hard" and (minutes is None or minutes < 30):
        raise FieldValidationError(
            "estimated_minutes",
            "для сложного маршрута нужно не менее 30 минут",
        )


def progress_payload(conn: sqlite3.Connection, route_row: sqlite3.Row, user_pk: int) -> dict:
    route_id = route_row["id"]
    checkpoints = checkpoint_rows(conn, route_id)
    done_rows = conn.execute(
        """
        SELECT p.checkpoint_id, p.completed_at, c.position
        FROM progress p
        JOIN checkpoints c ON c.route_id = p.route_id AND c.id = p.checkpoint_id
        WHERE p.user_id = ? AND p.route_id = ?
        ORDER BY c.position ASC
        """,
        (user_pk, route_id),
    ).fetchall()
    done_ids = {row["checkpoint_id"] for row in done_rows}
    next_checkpoint = next((cp for cp in checkpoints if cp["id"] not in done_ids), None)
    return {
        "route_id": route_id,
        "completed_checkpoint_ids": [row["checkpoint_id"] for row in done_rows],
        "completed_count": len(done_rows),
        "total_count": len(checkpoints),
        "next_checkpoint_id": next_checkpoint["id"] if next_checkpoint else None,
        "updated_at": max((row["completed_at"] for row in done_rows), default=None),
    }


def generate_route_id(conn: sqlite3.Connection, title: str) -> str:
    base = re.sub(r"[^a-z0-9]+", "-", title.casefold()).strip("-") or "route"
    candidate = base
    suffix = 2
    while conn.execute("SELECT 1 FROM routes WHERE id = ?", (candidate,)).fetchone():
        candidate = f"{base}-{suffix}"
        suffix += 1
    return candidate


def create_app(
    *,
    database_path: str | Path | None = None,
    token_ttl_seconds: int | None = None,
    seed_demo: bool | None = None,
    mode: str = "protected",
) -> FastAPI:
    """Create the API application.

    ``mode`` is accepted for compatibility with the original development server;
    this reference implementation is owner-scoped and therefore always protected.
    """
    import os

    del mode
    db_path = Path(database_path) if database_path is not None else database_path_from_env()
    ttl = int(
        token_ttl_seconds
        if token_ttl_seconds is not None
        else os.getenv("QUEST_TOKEN_TTL", "3600")
    )
    should_seed = (
        seed_demo
        if seed_demo is not None
        else os.getenv("QUEST_SEED_DEMO", "true").strip().lower() not in {"0", "false", "no"}
    )

    migrate_database(db_path)
    if should_seed:
        conn = connect_database(db_path)
        try:
            with transaction(conn, immediate=True):
                seed_demo_data(
                    conn,
                    {
                        "QUEST_WALKER_ONE_PASSWORD": os.getenv("QUEST_WALKER_ONE_PASSWORD"),
                        "QUEST_WALKER_TWO_PASSWORD": os.getenv("QUEST_WALKER_TWO_PASSWORD"),
                    },
                )
        finally:
            conn.close()

    app = FastAPI(title="City Quest Reference API", version="2.0.0")
    app.state.database_path = db_path
    app.state.token_ttl_seconds = ttl

    origins = os.getenv("QUEST_WEB_ORIGINS", "").split()
    if origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=origins,
            allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
            allow_headers=["Authorization", "Content-Type"],
        )

    @app.exception_handler(ApiError)
    async def api_error_handler(_request: Request, exc: ApiError):
        detail = {"code": exc.code, "message": exc.message}
        if exc.details:
            detail["details"] = exc.details
        headers = {"WWW-Authenticate": "Bearer"} if exc.status_code == 401 else None
        return JSONResponse(status_code=exc.status_code, content={"detail": detail}, headers=headers)

    @app.exception_handler(FieldValidationError)
    async def field_error_handler(_request: Request, exc: FieldValidationError):
        return JSONResponse(
            status_code=422,
            content={
                "detail": [
                    {
                        "loc": ["body", exc.field],
                        "msg": exc.message,
                        "type": "value_error",
                    }
                ]
            },
        )

    @app.post("/api/v1/session", response_model=SessionTokenOut)
    def login(payload: SessionCreate, conn: sqlite3.Connection = Depends(get_db)):
        row = conn.execute(
            "SELECT id, login, password_hash FROM users WHERE login = ?",
            (payload.username,),
        ).fetchone()
        if row is None or not verify_password(payload.password, row["password_hash"]):
            raise ApiError(401, "invalid_credentials", "Неверное имя пользователя или пароль")
        token = new_token()
        digest = token_digest(token)
        now = time.time()
        with transaction(conn, immediate=True):
            conn.execute(
                """
                INSERT INTO sessions(token_hash, user_id, created_at, expires_at, revoked_at)
                VALUES (?, ?, ?, ?, NULL)
                """,
                (digest, row["id"], utc_now(), now + ttl),
            )
        return {"user_id": row["login"], "access_token": token, "expires_in": ttl}

    @app.get("/api/v1/session", response_model=SessionCheckOut)
    def session_check(session: sqlite3.Row = Depends(require_session)):
        remaining = max(0, int(float(session["expires_at"]) - time.time()))
        return {"user_id": session["login"], "expires_in": remaining}

    @app.delete("/api/v1/session", status_code=204)
    def logout(session: sqlite3.Row = Depends(require_session), conn: sqlite3.Connection = Depends(get_db)):
        with transaction(conn, immediate=True):
            conn.execute(
                "UPDATE sessions SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL",
                (utc_now(), session["token_hash"]),
            )
        return Response(status_code=204)

    @app.get("/api/v1/routes", response_model=RoutePageOut)
    def list_routes(
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
        limit: int = Query(default=20, ge=1, le=100),
        offset: int = Query(default=0, ge=0),
        q: str | None = None,
        difficulty: Difficulty | None = None,
        search_in: Literal["title", "title_or_district"] = "title",
    ):
        rows = conn.execute(
            "SELECT * FROM routes WHERE owner_id = ? ORDER BY created_at ASC, id ASC",
            (session["user_pk"],),
        ).fetchall()
        if difficulty is not None:
            rows = [row for row in rows if row["difficulty"] == difficulty]
        if q is not None and q.strip():
            needle = q.strip().casefold()
            def matches(row: sqlite3.Row) -> bool:
                in_title = needle in row["title"].casefold()
                if search_in == "title":
                    return in_title
                return in_title or needle in row["district"].casefold()
            rows = [row for row in rows if matches(row)]
        page = rows[offset : offset + limit]
        next_offset = offset + limit if offset + limit < len(rows) else None
        return {"items": [route_summary(row) for row in page], "next_offset": next_offset}

    @app.post("/api/v1/routes", status_code=201, response_model=RouteOut)
    def create_route(
        payload: RouteCreate,
        response: Response,
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
    ):
        validate_hard_rule(payload.difficulty, payload.estimated_minutes)
        now = utc_now()
        with transaction(conn, immediate=True):
            route_id = generate_route_id(conn, payload.title)
            conn.execute(
                """
                INSERT INTO routes(
                    id, owner_id, title, district, difficulty, estimated_minutes,
                    created_at, updated_at, line_geojson
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
                """,
                (
                    route_id,
                    session["user_pk"],
                    payload.title,
                    payload.district,
                    payload.difficulty,
                    payload.estimated_minutes,
                    now,
                    now,
                ),
            )
            row = owner_route(conn, route_id, session["user_pk"])
        response.headers["Location"] = f"/api/v1/routes/{route_id}"
        return route_payload(conn, row)

    @app.get("/api/v1/routes/{route_id}", response_model=RouteOut)
    def get_route(
        route_id: str,
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
    ):
        return route_payload(conn, owner_route(conn, route_id, session["user_pk"]))

    @app.patch("/api/v1/routes/{route_id}", response_model=RouteOut)
    def patch_route(
        route_id: str,
        payload: RoutePatch,
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
    ):
        changes = payload.model_dump(exclude_unset=True)
        with transaction(conn, immediate=True):
            row = owner_route(conn, route_id, session["user_pk"])
            if not changes:
                return route_payload(conn, row)
            difficulty = changes.get("difficulty", row["difficulty"])
            minutes = changes.get("estimated_minutes", row["estimated_minutes"])
            validate_hard_rule(difficulty, minutes)
            assignments: list[str] = []
            values: list[object] = []
            for field in ("title", "district", "difficulty", "estimated_minutes"):
                if field in changes:
                    assignments.append(f"{field} = ?")
                    values.append(changes[field])
            assignments.append("updated_at = ?")
            values.append(utc_now())
            values.extend([route_id, session["user_pk"]])
            conn.execute(
                f"UPDATE routes SET {', '.join(assignments)} WHERE id = ? AND owner_id = ?",
                values,
            )
            updated = owner_route(conn, route_id, session["user_pk"])
            return route_payload(conn, updated)

    @app.delete("/api/v1/routes/{route_id}", status_code=204)
    def delete_route(
        route_id: str,
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
    ):
        with transaction(conn, immediate=True):
            owner_route(conn, route_id, session["user_pk"])
            conn.execute(
                "DELETE FROM routes WHERE id = ? AND owner_id = ?",
                (route_id, session["user_pk"]),
            )
        return Response(status_code=204)

    @app.get("/api/v1/routes/{route_id}/progress", response_model=ProgressOut)
    def get_progress(
        route_id: str,
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
    ):
        row = owner_route(conn, route_id, session["user_pk"])
        return progress_payload(conn, row, session["user_pk"])

    @app.put("/api/v1/routes/{route_id}/progress/{checkpoint_id}", response_model=ProgressOut)
    def mark_checkpoint(
        route_id: str,
        checkpoint_id: str,
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
    ):
        # BEGIN IMMEDIATE serializes concurrent markers for this SQLite database.
        # Repeating an already recorded checkpoint is deliberately idempotent and
        # returns the stored state without creating a duplicate or changing its timestamp.
        with transaction(conn, immediate=True):
            row = owner_route(conn, route_id, session["user_pk"])
            checkpoint = conn.execute(
                "SELECT * FROM checkpoints WHERE route_id = ? AND id = ?",
                (route_id, checkpoint_id),
            ).fetchone()
            if checkpoint is None:
                owner = conn.execute(
                    """
                    SELECT c.route_id FROM checkpoints c
                    JOIN routes r ON r.id = c.route_id
                    WHERE c.id = ? AND r.owner_id = ? LIMIT 1
                    """,
                    (checkpoint_id, session["user_pk"]),
                ).fetchone()
                raise ApiError(
                    404,
                    "checkpoint_not_found",
                    f"Контрольная точка {checkpoint_id!r} не относится к маршруту {route_id!r}",
                    {"owner_route_id": owner["route_id"] if owner else None},
                )
            before = progress_payload(conn, row, session["user_pk"])
            if checkpoint_id in before["completed_checkpoint_ids"]:
                return before
            expected = before["next_checkpoint_id"]
            if expected is None or checkpoint_id != expected:
                raise ApiError(
                    409,
                    "checkpoint_order_conflict",
                    "Точку нельзя отметить раньше предыдущей контрольной точки",
                    {"expected_checkpoint_id": expected, "progress": before},
                )
            conn.execute(
                """
                INSERT INTO progress(user_id, route_id, checkpoint_id, completed_at)
                VALUES (?, ?, ?, ?)
                """,
                (session["user_pk"], route_id, checkpoint_id, utc_now()),
            )
            return progress_payload(conn, row, session["user_pk"])

    @app.get("/api/v1/routes/{route_id}/snapshot", response_model=SnapshotOut)
    def get_snapshot(
        route_id: str,
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
    ):
        row = owner_route(conn, route_id, session["user_pk"])
        return {
            "route": route_payload(conn, row),
            "progress": progress_payload(conn, row, session["user_pk"]),
        }

    @app.get("/api/v1/routes/{route_id}/map", response_model=MapOut)
    def get_map(
        route_id: str,
        session: sqlite3.Row = Depends(require_session),
        conn: sqlite3.Connection = Depends(get_db),
    ):
        row = owner_route(conn, route_id, session["user_pk"])
        if not row["line_geojson"]:
            raise ApiError(404, "map_not_found", f"Для маршрута {route_id!r} нет учебной геометрии")
        line = json.loads(row["line_geojson"])
        features: list[dict] = [
            {
                "type": "Feature",
                "id": route_id,
                "properties": {"id": route_id, "kind": "route", "title": row["title"]},
                "geometry": {"type": "LineString", "coordinates": line},
            }
        ]
        for cp in checkpoint_rows(conn, route_id):
            if cp["latitude"] is None or cp["longitude"] is None:
                continue
            features.append(
                {
                    "type": "Feature",
                    "id": cp["id"],
                    "properties": {
                        "id": cp["id"],
                        "kind": "checkpoint",
                        "title": cp["title"],
                        "position": cp["position"],
                    },
                    "geometry": {
                        "type": "Point",
                        "coordinates": [cp["longitude"], cp["latitude"]],
                    },
                }
            )
        return {"type": "FeatureCollection", "features": features}

    return app


class LazyReferenceApp:
    """ASGI wrapper that delays configured initialization until server startup.

    Importing ``app.create_app`` in tests therefore has no filesystem side effects,
    while ``uvicorn app:app`` still creates/migrates/seeds the configured database
    during ASGI lifespan startup.
    """

    def __init__(self) -> None:
        self._app: FastAPI | None = None

    async def __call__(self, scope, receive, send) -> None:
        if self._app is None:
            self._app = create_app()
        await self._app(scope, receive, send)


app = LazyReferenceApp()
