"""Локальный учебный FastAPI-стенд «Городского квеста» для ЛР 10–14a.

Стенд намеренно самодостаточен: данные хранятся в памяти процесса, внешние
сервисы и аккаунты не используются. Основной объект для uvicorn — ``app``.
"""

from __future__ import annotations

import os
import re
import secrets
import time
from copy import deepcopy
from datetime import datetime, timezone
from enum import Enum
from typing import Annotated, Any, Iterable, Literal

from fastapi import Depends, FastAPI, Header, Query, Request, Response, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, field_validator


class Difficulty(str, Enum):
    easy = "easy"
    medium = "medium"
    hard = "hard"


class RouteCreate(BaseModel):
    title: str
    district: str
    difficulty: Difficulty
    estimated_minutes: int | None = None

    @field_validator("title", "district")
    @classmethod
    def non_empty_trimmed(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("нужна непустая строка")
        return value

    @field_validator("estimated_minutes")
    @classmethod
    def positive_minutes(cls, value: int | None) -> int | None:
        if value is not None and value <= 0:
            raise ValueError("нужно целое число больше 0")
        return value


class RoutePatch(BaseModel):
    title: str | None = None
    district: str | None = None
    difficulty: Difficulty | None = None
    estimated_minutes: int | None = None

    @field_validator("title", "district")
    @classmethod
    def non_empty_trimmed(cls, value: str | None) -> str | None:
        if value is None:
            return value
        value = value.strip()
        if not value:
            raise ValueError("нужна непустая строка")
        return value

    @field_validator("estimated_minutes")
    @classmethod
    def positive_minutes(cls, value: int | None) -> int | None:
        if value is not None and value <= 0:
            raise ValueError("нужно целое число больше 0")
        return value


class SessionCreate(BaseModel):
    username: str
    password: str


class ApiError(Exception):
    def __init__(
        self,
        status_code: int,
        code: str,
        message: str,
        details: dict[str, Any] | None = None,
    ) -> None:
        self.status_code = status_code
        self.code = code
        self.message = message
        self.details = details or {}


class FieldValidationError(Exception):
    def __init__(self, field: str, message: str) -> None:
        self.field = field
        self.message = message


PASSWORD_ENVIRON = {
    "walker-one": "QUEST_WALKER_ONE_PASSWORD",
    "walker-two": "QUEST_WALKER_TWO_PASSWORD",
}


CHECKPOINT_MARKET = {
    "id": "market-gate",
    "title": "Ворота старого рынка",
    "hint": "Найдите вывеску крытой торговой галереи у главного входа.",
    "position": 1,
}
CHECKPOINT_MARKET_ROWS = {
    "id": "market-rows",
    "title": "Старые торговые ряды",
    "hint": "Сравните вывески над арками торговых рядов.",
    "position": 2,
}

CHECKPOINTS_TRAM = [
    {
        "id": "tram-depot",
        "title": "Старое депо",
        "hint": "Осмотрите ворота депо и найдите номер первой линии.",
        "position": 1,
    },
    {
        "id": "tram-clock",
        "title": "Часы у конечной остановки",
        "hint": "Сверьте время на часах над павильоном конечной остановки.",
        "position": 2,
    },
]


def initial_routes(profile: str = "13") -> dict[str, dict[str, Any]]:
    """Исходный серверный набор ЛР 10, включая данные варианта Q01."""
    rows = [
        {
            "id": "courtyard-signs",
            "title": "Знаки старых дворов",
            "district": "Дворы у канала",
            "difficulty": "easy",
            "estimated_minutes": None,
            "checkpoints": [],
        },
        {
            "id": "market-secrets",
            "title": "Секреты старого рынка",
            "district": "Торговые ряды",
            "difficulty": "medium",
            "estimated_minutes": 25,
            "checkpoints": [deepcopy(CHECKPOINT_MARKET)],
        },
        {
            "id": "tram-trail",
            "title": "Тропа старого трамвая",
            "district": "Трамвайное депо",
            "difficulty": "medium",
            "estimated_minutes": 40,
            "checkpoints": deepcopy(CHECKPOINTS_TRAM),
        },
    ]
    routes = {row["id"]: row for row in rows}
    if profile == "12":
        routes["market-secrets"]["checkpoints"].append(deepcopy(CHECKPOINT_MARKET_ROWS))
    return routes


GEOMETRY: dict[str, dict[str, Any]] = {
    "market-secrets": {
        "line": [[30.32980, 59.93120], [30.33110, 59.93170], [30.33240, 59.93220]],
        "points": {
            "market-gate": [30.32980, 59.93120],
            "market-rows": [30.33240, 59.93220],
        },
    },
    "tram-trail": {
        "line": [[30.35600, 59.91800], [30.35920, 59.91920], [30.36200, 59.92050]],
        "points": {
            "tram-depot": [30.35600, 59.91800],
            "tram-clock": [30.36200, 59.92050],
        },
    },
}


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def sorted_checkpoints(route: dict[str, Any]) -> list[dict[str, Any]]:
    return sorted(route.get("checkpoints", []), key=lambda item: item.get("position", 0))


def route_public(route: dict[str, Any], include_checkpoints: bool) -> dict[str, Any]:
    result = {
        "id": route["id"],
        "title": route["title"],
        "district": route["district"],
        "difficulty": route["difficulty"],
        "estimated_minutes": route["estimated_minutes"],
    }
    if include_checkpoints:
        result["checkpoints"] = deepcopy(sorted_checkpoints(route))
    return result


def route_not_found(route_id: str) -> ApiError:
    return ApiError(
        status.HTTP_404_NOT_FOUND,
        "route_not_found",
        f"Маршрут {route_id!r} не найден",
    )


def validate_hard_route(difficulty: str, estimated_minutes: int | None) -> None:
    # Индивидуальное правило Q01: сложный маршрут занимает не менее 30 минут.
    if difficulty == "hard" and (estimated_minutes is None or estimated_minutes < 30):
        raise FieldValidationError(
            "estimated_minutes",
            "для сложного маршрута нужно не менее 30 минут",
        )


def checkpoint_route_index(routes: Iterable[dict[str, Any]]) -> dict[str, str]:
    index: dict[str, str] = {}
    for route in routes:
        for checkpoint in route.get("checkpoints", []):
            index[checkpoint["id"]] = route["id"]
    return index


def create_app(
    mode: str | None = None,
    token_ttl_seconds: int | None = None,
    profile: str | None = None,
) -> FastAPI:
    app = FastAPI(
        title="City Quest Educational API",
        version="1.0.0",
        description="Локальный учебный стенд FastAPI для лабораторных 10–14a.",
    )
    app.state.mode = mode or os.getenv("QUEST_MODE", "demo")
    if app.state.mode not in {"demo", "protected"}:
        raise ValueError("mode must be 'demo' or 'protected'")
    app.state.token_ttl_seconds = token_ttl_seconds or int(os.getenv("QUEST_TOKEN_TTL", "3600"))
    profile = profile or os.getenv("QUEST_PROFILE", "13")
    if profile not in {"12", "13"}:
        raise ValueError("QUEST_PROFILE must be '12' or '13'")
    app.state.routes = initial_routes(profile)
    passwords = {user: os.getenv(key) for user, key in PASSWORD_ENVIRON.items()}
    origins = os.getenv("QUEST_WEB_ORIGINS", "").split()
    if origins and app.state.mode == "demo":
        app.add_middleware(
            CORSMiddleware,
            allow_origins=origins,
            allow_methods=["GET", "POST", "PATCH", "DELETE"],
            allow_headers=["Accept", "Content-Type"],
        )
    app.state.sessions: dict[str, dict[str, Any]] = {}
    app.state.progress: dict[str, dict[str, dict[str, Any]]] = {}

    @app.exception_handler(ApiError)
    async def api_error_handler(_: Request, exc: ApiError) -> JSONResponse:
        headers = {"WWW-Authenticate": "Bearer"} if exc.status_code == 401 else None
        detail: dict[str, Any] = {"code": exc.code, "message": exc.message}
        if exc.details:
            detail["details"] = exc.details
        return JSONResponse(status_code=exc.status_code, content={"detail": detail}, headers=headers)

    @app.exception_handler(FieldValidationError)
    async def field_validation_handler(_: Request, exc: FieldValidationError) -> JSONResponse:
        return JSONResponse(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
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

    def authentication_error() -> ApiError:
        return ApiError(
            status.HTTP_401_UNAUTHORIZED,
            "invalid_token",
            "Нужен действительный Bearer-токен учебной сессии",
        )

    def checked_session(authorization: str | None) -> tuple[str, dict[str, Any]]:
        if not authorization or not authorization.startswith("Bearer "):
            raise authentication_error()
        token = authorization.removeprefix("Bearer ").strip()
        session = app.state.sessions.get(token)
        now = time.time()
        if not session or session["expires_at"] <= now:
            if session:
                app.state.sessions.pop(token, None)
            raise authentication_error()
        return token, session

    async def authenticated_user(authorization: Annotated[str | None, Header()] = None) -> str:
        return checked_session(authorization)[1]["user_id"]

    async def catalog_user(
        request: Request,
        authorization: Annotated[str | None, Header()] = None,
    ) -> str | None:
        if request.app.state.mode == "demo":
            return None
        return checked_session(authorization)[1]["user_id"]

    def get_route_or_404(route_id: str) -> dict[str, Any]:
        route = app.state.routes.get(route_id)
        if route is None:
            raise route_not_found(route_id)
        return route

    def make_progress(route_id: str, completed: Iterable[str], updated_at: str | None = None) -> dict[str, Any]:
        route = get_route_or_404(route_id)
        checkpoints = sorted_checkpoints(route)
        ordered_completed = [cp["id"] for cp in checkpoints if cp["id"] in set(completed)]
        completed_set = set(ordered_completed)
        next_checkpoint = next((cp["id"] for cp in checkpoints if cp["id"] not in completed_set), None)
        return {
            "route_id": route_id,
            "completed_checkpoint_ids": ordered_completed,
            "completed_count": len(ordered_completed),
            "total_count": len(checkpoints),
            "next_checkpoint_id": next_checkpoint,
            "updated_at": updated_at,
        }

    def progress_for(user_id: str, route_id: str) -> dict[str, Any]:
        get_route_or_404(route_id)
        record = app.state.progress.setdefault(user_id, {}).get(route_id)
        if record is None:
            return make_progress(route_id, [])
        return make_progress(route_id, record["completed"], record.get("updated_at"))

    def save_progress(user_id: str, route_id: str, completed: Iterable[str]) -> dict[str, Any]:
        now = utc_now()
        app.state.progress.setdefault(user_id, {})[route_id] = {
            "completed": list(completed),
            "updated_at": now,
        }
        return make_progress(route_id, completed, now)

    @app.post("/api/v1/session", status_code=status.HTTP_200_OK)
    async def login(payload: SessionCreate) -> dict[str, Any]:
        password = passwords.get(payload.username)
        if not password or not secrets.compare_digest(payload.password.encode(), password.encode()):
            raise ApiError(
                status.HTTP_401_UNAUTHORIZED,
                "invalid_credentials",
                "Неверное имя пользователя или пароль",
            )
        token = secrets.token_urlsafe(32)
        expires_at = time.time() + app.state.token_ttl_seconds
        app.state.sessions[token] = {"user_id": payload.username, "expires_at": expires_at}
        return {
            "user_id": payload.username,
            "access_token": token,
            "expires_in": app.state.token_ttl_seconds,
        }

    @app.get("/api/v1/session")
    async def check_session(authorization: Annotated[str | None, Header()] = None) -> dict[str, Any]:
        _, session = checked_session(authorization)
        return {
            "user_id": session["user_id"],
            "expires_in": max(0, int(session["expires_at"] - time.time())),
        }

    @app.delete("/api/v1/session", status_code=status.HTTP_204_NO_CONTENT)
    async def logout(
        authorization: Annotated[str | None, Header()] = None,
    ) -> Response:
        token, _ = checked_session(authorization)
        app.state.sessions.pop(token, None)
        return Response(status_code=status.HTTP_204_NO_CONTENT)

    @app.get("/api/v1/routes")
    async def list_routes(
        _: str | None = Depends(catalog_user),
        q: str | None = None,
        difficulty: Difficulty | None = None,
        offset: Annotated[int, Query(ge=0)] = 0,
        limit: Annotated[int, Query(ge=1, le=100)] = 20,
        search_in: Literal["title", "title_or_district"] = "title",
    ) -> dict[str, Any]:
        rows = list(app.state.routes.values())
        if q is not None and q.strip():
            needle = q.strip().casefold()
            if search_in == "title_or_district":
                rows = [
                    row
                    for row in rows
                    if needle in row["title"].casefold() or needle in row["district"].casefold()
                ]
            else:
                rows = [row for row in rows if needle in row["title"].casefold()]
        if difficulty is not None:
            rows = [row for row in rows if row["difficulty"] == difficulty.value]
        page = rows[offset : offset + limit]
        has_more = offset + limit < len(rows)
        return {
            "items": [route_public(row, include_checkpoints=False) for row in page],
            "next_offset": offset + limit if has_more else None,
        }

    @app.post("/api/v1/routes", status_code=status.HTTP_201_CREATED)
    async def create_route(
        payload: RouteCreate,
        response: Response,
        _: str | None = Depends(catalog_user),
    ) -> dict[str, Any]:
        validate_hard_route(payload.difficulty.value, payload.estimated_minutes)
        base = re.sub(r"[^a-z0-9]+", "-", payload.title.casefold()).strip("-") or "route"
        route_id = base
        counter = 2
        while route_id in app.state.routes:
            route_id = f"{base}-{counter}"
            counter += 1
        route = {
            "id": route_id,
            "title": payload.title,
            "district": payload.district,
            "difficulty": payload.difficulty.value,
            "estimated_minutes": payload.estimated_minutes,
            "checkpoints": [],
        }
        app.state.routes[route_id] = route
        response.headers["Location"] = f"/api/v1/routes/{route_id}"
        return route_public(route, include_checkpoints=True)

    @app.get("/api/v1/routes/{route_id}")
    async def get_route(
        route_id: str,
        _: str | None = Depends(catalog_user),
    ) -> dict[str, Any]:
        return route_public(get_route_or_404(route_id), include_checkpoints=True)

    @app.patch("/api/v1/routes/{route_id}")
    async def patch_route(
        route_id: str,
        payload: RoutePatch,
        _: str | None = Depends(catalog_user),
    ) -> dict[str, Any]:
        route = get_route_or_404(route_id)
        changed = payload.model_dump(exclude_unset=True)
        candidate = deepcopy(route)
        candidate.update(changed)
        if candidate["difficulty"] in {Difficulty.hard, "hard"}:
            validate_hard_route(
                candidate["difficulty"].value if isinstance(candidate["difficulty"], Difficulty) else candidate["difficulty"],
                candidate["estimated_minutes"],
            )
        route.update(changed)
        route["difficulty"] = route["difficulty"].value if isinstance(route["difficulty"], Difficulty) else route["difficulty"]
        return route_public(route, include_checkpoints=True)

    @app.delete("/api/v1/routes/{route_id}", status_code=status.HTTP_204_NO_CONTENT)
    async def delete_route(
        route_id: str,
        _: str | None = Depends(catalog_user),
    ) -> Response:
        get_route_or_404(route_id)
        del app.state.routes[route_id]
        return Response(status_code=status.HTTP_204_NO_CONTENT)

    @app.get("/api/v1/routes/{route_id}/progress")
    async def get_progress(
        route_id: str,
        user_id: str = Depends(authenticated_user),
    ) -> dict[str, Any]:
        return progress_for(user_id, route_id)

    @app.put("/api/v1/routes/{route_id}/progress/{checkpoint_id}")
    async def mark_checkpoint(
        route_id: str,
        checkpoint_id: str,
        user_id: str = Depends(authenticated_user),
    ) -> dict[str, Any]:
        route = get_route_or_404(route_id)
        checkpoints = sorted_checkpoints(route)
        route_checkpoint_ids = [cp["id"] for cp in checkpoints]
        all_checkpoint_index = checkpoint_route_index(app.state.routes.values())
        if checkpoint_id not in route_checkpoint_ids:
            details = {"owner_route_id": all_checkpoint_index.get(checkpoint_id)}
            raise ApiError(
                status.HTTP_404_NOT_FOUND,
                "checkpoint_not_found",
                f"Контрольная точка {checkpoint_id!r} не относится к маршруту {route_id!r}",
                details,
            )

        current = progress_for(user_id, route_id)
        completed = list(current["completed_checkpoint_ids"])
        if checkpoint_id in completed:
            return make_progress(
                route_id,
                completed,
                app.state.progress[user_id][route_id].get("updated_at"),
            )

        expected = current["next_checkpoint_id"]
        if checkpoint_id != expected:
            raise ApiError(
                status.HTTP_409_CONFLICT,
                "checkpoint_order_conflict",
                "Точку нельзя отметить раньше предыдущей контрольной точки",
                {"expected_checkpoint_id": expected, "progress": current},
            )
        completed.append(checkpoint_id)
        return save_progress(user_id, route_id, completed)

    @app.get("/api/v1/routes/{route_id}/snapshot")
    async def get_snapshot(
        route_id: str,
        user_id: str = Depends(authenticated_user),
    ) -> dict[str, Any]:
        route = get_route_or_404(route_id)
        return {
            "route": route_public(route, include_checkpoints=True),
            "progress": progress_for(user_id, route_id),
        }

    @app.get("/api/v1/routes/{route_id}/map")
    async def get_map(
        route_id: str,
        _: str | None = Depends(catalog_user),
    ) -> dict[str, Any]:
        route = get_route_or_404(route_id)
        geometry = GEOMETRY.get(route_id)
        if geometry is None:
            raise ApiError(
                status.HTTP_404_NOT_FOUND,
                "map_not_found",
                f"Для маршрута {route_id!r} нет учебной геометрии",
            )
        features: list[dict[str, Any]] = [
            {
                "type": "Feature",
                "id": route_id,
                "properties": {"id": route_id, "kind": "route", "title": route["title"]},
                "geometry": {"type": "LineString", "coordinates": geometry["line"]},
            }
        ]
        for checkpoint in sorted_checkpoints(route):
            coordinates = geometry["points"].get(checkpoint["id"])
            if coordinates is None:
                continue
            features.append(
                {
                    "type": "Feature",
                    "id": checkpoint["id"],
                    "properties": {
                        "id": checkpoint["id"],
                        "kind": "checkpoint",
                        "title": checkpoint["title"],
                        "position": checkpoint["position"],
                    },
                    "geometry": {"type": "Point", "coordinates": coordinates},
                }
            )
        return {"type": "FeatureCollection", "features": features}

    return app


app = create_app()
