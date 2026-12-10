from __future__ import annotations

import os
import secrets

import pytest
from fastapi.testclient import TestClient

from app import PASSWORD_ENVIRON, create_app


@pytest.fixture(autouse=True)
def local_passwords(monkeypatch: pytest.MonkeyPatch) -> None:
    for key in PASSWORD_ENVIRON.values():
        monkeypatch.setenv(key, secrets.token_urlsafe(24))


@pytest.fixture()
def client() -> TestClient:
    return TestClient(create_app(mode="demo", token_ttl_seconds=3600))


@pytest.fixture()
def protected_client() -> TestClient:
    return TestClient(create_app(mode="protected", token_ttl_seconds=3600))


def login(client: TestClient, username: str) -> dict[str, str]:
    response = client.post(
        "/api/v1/session",
        json={"username": username, "password": os.environ[PASSWORD_ENVIRON[username]]},
    )
    assert response.status_code == 200, response.text
    token = response.json()["access_token"]
    return {"Authorization": f"Bearer {token}"}


def test_catalog_pagination_search_and_filter(client: TestClient) -> None:
    first = client.get("/api/v1/routes", params={"limit": 2})
    assert first.status_code == 200
    assert [item["id"] for item in first.json()["items"]] == [
        "courtyard-signs",
        "market-secrets",
    ]
    assert first.json()["next_offset"] == 2

    second = client.get("/api/v1/routes", params={"limit": 2, "offset": 2})
    assert second.status_code == 200
    assert [item["id"] for item in second.json()["items"]] == ["tram-trail"]
    assert second.json()["next_offset"] is None

    market = client.get("/api/v1/routes", params={"q": "рынка", "difficulty": "medium"})
    assert market.status_code == 200
    assert [item["id"] for item in market.json()["items"]] == ["market-secrets"]

    easy = client.get("/api/v1/routes", params={"q": "рынка", "difficulty": "easy"})
    assert easy.status_code == 200
    assert easy.json() == {"items": [], "next_offset": None}

    district = client.get(
        "/api/v1/routes",
        params={"q": "торговые", "difficulty": "medium", "search_in": "title_or_district"},
    )
    assert [item["id"] for item in district.json()["items"]] == ["market-secrets"]


def test_route_card_has_q01_initial_data_and_checkpoints(client: TestClient) -> None:
    response = client.get("/api/v1/routes/market-secrets")
    assert response.status_code == 200
    body = response.json()
    assert body["title"] == "Секреты старого рынка"
    assert body["district"] == "Торговые ряды"
    assert body["difficulty"] == "medium"
    assert body["estimated_minutes"] == 25
    assert [cp["id"] for cp in body["checkpoints"]] == ["market-gate"]

    missing = client.get("/api/v1/routes/not-there")
    assert missing.status_code == 404
    assert missing.json()["detail"]["code"] == "route_not_found"


def test_crud_partial_patch_explicit_null_and_delete(client: TestClient) -> None:
    created = client.post(
        "/api/v1/routes",
        json={
            "title": "Голоса набережной",
            "district": "Старый центр",
            "difficulty": "easy",
            "estimated_minutes": 30,
        },
    )
    assert created.status_code == 201, created.text
    body = created.json()
    route_id = body["id"]
    assert created.headers["location"] == f"/api/v1/routes/{route_id}"
    assert body["estimated_minutes"] == 30

    patched = client.patch(f"/api/v1/routes/{route_id}", json={"district": "Речной квартал"})
    assert patched.status_code == 200
    assert patched.json()["district"] == "Речной квартал"
    assert patched.json()["estimated_minutes"] == 30

    cleared = client.patch(f"/api/v1/routes/{route_id}", json={"estimated_minutes": None})
    assert cleared.status_code == 200
    assert cleared.json()["estimated_minutes"] is None

    deleted = client.delete(f"/api/v1/routes/{route_id}")
    assert deleted.status_code == 204
    assert deleted.content == b""
    assert client.get(f"/api/v1/routes/{route_id}").status_code == 404


@pytest.mark.parametrize(
    ("payload", "field"),
    [
        ({"title": "", "district": "Район", "difficulty": "easy"}, "title"),
        ({"title": "Маршрут", "district": "Район", "difficulty": "easy", "estimated_minutes": 0}, "estimated_minutes"),
        ({"title": "Маршрут", "district": "Район", "difficulty": "hard", "estimated_minutes": 29}, "estimated_minutes"),
        ({"title": "Маршрут", "district": "Район", "difficulty": "hard"}, "estimated_minutes"),
    ],
)
def test_structured_422_field_errors(client: TestClient, payload: dict, field: str) -> None:
    response = client.post("/api/v1/routes", json=payload)
    assert response.status_code == 422, response.text
    detail = response.json()["detail"]
    assert isinstance(detail, list)
    assert detail[0]["loc"][-1] == field
    assert detail[0]["msg"]


def test_session_login_check_logout_and_wrong_password(client: TestClient) -> None:
    wrong = client.post(
        "/api/v1/session",
        json={"username": "walker-one", "password": "wrong"},
    )
    assert wrong.status_code == 401
    assert wrong.json()["detail"]["code"] == "invalid_credentials"

    created = client.post(
        "/api/v1/session",
        json={
            "username": "walker-one",
            "password": os.environ[PASSWORD_ENVIRON["walker-one"]],
        },
    )
    assert created.status_code == 200
    body = created.json()
    assert body["user_id"] == "walker-one"
    assert body["access_token"]
    assert body["expires_in"] > 0

    headers = {"Authorization": f"Bearer {body['access_token']}"}
    checked = client.get("/api/v1/session", headers=headers)
    assert checked.status_code == 200
    assert checked.json()["user_id"] == "walker-one"
    assert checked.json()["expires_in"] > 0

    assert client.delete("/api/v1/session", headers=headers).status_code == 204
    assert client.get("/api/v1/session", headers=headers).status_code == 401


def test_q01_progress_profiles_agree_with_geometry() -> None:
    for profile, total in (("12", 2), ("13", 1)):
        with TestClient(create_app(profile=profile, mode="protected")) as client:
            headers = login(client, "walker-one")
            path = "/api/v1/routes/market-secrets"
            route = client.get(path, headers=headers).json()
            marked = client.put(f"{path}/progress/market-gate", headers=headers)
            assert marked.status_code == 200
            assert marked.json()["total_count"] == total
            assert marked.json()["completed_count"] == 1
            geometry = client.get(f"{path}/map", headers=headers).json()
            assert [feature["id"] for feature in geometry["features"][1:]] == [
                point["id"] for point in route["checkpoints"]
            ]


def test_progress_order_conflict_repeat_and_two_users(client: TestClient) -> None:
    headers_one = login(client, "walker-one")
    headers_two = login(client, "walker-two")

    initial = client.get("/api/v1/routes/tram-trail/progress", headers=headers_one)
    assert initial.status_code == 200
    assert initial.json()["completed_checkpoint_ids"] == []
    assert initial.json()["next_checkpoint_id"] == "tram-depot"

    skipped = client.put("/api/v1/routes/tram-trail/progress/tram-clock", headers=headers_one)
    assert skipped.status_code == 409
    assert skipped.json()["detail"]["code"] == "checkpoint_order_conflict"
    assert skipped.json()["detail"]["details"]["expected_checkpoint_id"] == "tram-depot"

    first = client.put("/api/v1/routes/tram-trail/progress/tram-depot", headers=headers_one)
    assert first.status_code == 200
    assert first.json()["completed_checkpoint_ids"] == ["tram-depot"]
    assert first.json()["completed_count"] == 1
    assert first.json()["total_count"] == 2
    assert first.json()["next_checkpoint_id"] == "tram-clock"

    repeated = client.put("/api/v1/routes/tram-trail/progress/tram-depot", headers=headers_one)
    assert repeated.status_code == 200
    assert repeated.json()["completed_checkpoint_ids"] == ["tram-depot"]
    assert repeated.json()["next_checkpoint_id"] == "tram-clock"

    other_user = client.get("/api/v1/routes/tram-trail/progress", headers=headers_two)
    assert other_user.status_code == 200
    assert other_user.json()["completed_checkpoint_ids"] == []
    assert other_user.json()["next_checkpoint_id"] == "tram-depot"

    finished = client.put("/api/v1/routes/tram-trail/progress/tram-clock", headers=headers_one)
    assert finished.status_code == 200
    assert finished.json()["completed_checkpoint_ids"] == ["tram-depot", "tram-clock"]
    assert finished.json()["next_checkpoint_id"] is None

    wrong_route = client.put("/api/v1/routes/market-secrets/progress/tram-depot", headers=headers_one)
    assert wrong_route.status_code == 404


def test_snapshot_contains_consistent_route_and_personal_progress(client: TestClient) -> None:
    headers_one = login(client, "walker-one")
    headers_two = login(client, "walker-two")
    client.put("/api/v1/routes/tram-trail/progress/tram-depot", headers=headers_one)

    snapshot = client.get("/api/v1/routes/tram-trail/snapshot", headers=headers_one)
    assert snapshot.status_code == 200
    body = snapshot.json()
    assert body["route"]["id"] == "tram-trail"
    assert body["progress"]["route_id"] == "tram-trail"
    assert body["route"]["checkpoints"][0]["hint"]
    assert body["progress"]["completed_checkpoint_ids"] == ["tram-depot"]

    other = client.get("/api/v1/routes/tram-trail/snapshot", headers=headers_two)
    assert other.json()["progress"]["completed_checkpoint_ids"] == []


def test_progress_and_snapshot_require_session_in_demo(client: TestClient) -> None:
    assert client.get("/api/v1/routes/tram-trail/progress").status_code == 401
    assert client.get("/api/v1/routes/tram-trail/snapshot").status_code == 401


def test_map_feature_collection_and_missing_geometry(client: TestClient) -> None:
    response = client.get("/api/v1/routes/market-secrets/map")
    assert response.status_code == 200
    body = response.json()
    assert body["type"] == "FeatureCollection"
    kinds = [feature["properties"]["kind"] for feature in body["features"]]
    assert "route" in kinds
    assert "checkpoint" in kinds
    line = next(f for f in body["features"] if f["properties"]["kind"] == "route")
    point = next(f for f in body["features"] if f["properties"]["kind"] == "checkpoint")
    assert line["id"] == "market-secrets"
    assert point["id"] == "market-gate"
    assert point["properties"]["position"] == 1
    assert len(point["geometry"]["coordinates"]) == 2

    missing = client.get("/api/v1/routes/courtyard-signs/map")
    assert missing.status_code == 404
    assert missing.json()["detail"]["code"] == "map_not_found"


def test_protected_mode_requires_bearer_for_catalog_and_crud(protected_client: TestClient) -> None:
    assert protected_client.get("/api/v1/routes").status_code == 401
    assert protected_client.get("/api/v1/routes/market-secrets").status_code == 401
    assert protected_client.get("/api/v1/routes/market-secrets/map").status_code == 401

    headers = login(protected_client, "walker-one")
    assert protected_client.get("/api/v1/routes", headers=headers).status_code == 200
    assert protected_client.get("/api/v1/routes/market-secrets/map", headers=headers).status_code == 200


def test_invalid_query_values_are_structured_validation_errors(client: TestClient) -> None:
    bad_limit = client.get("/api/v1/routes", params={"limit": 0})
    assert bad_limit.status_code == 422
    assert bad_limit.json()["detail"][0]["loc"][-1] == "limit"

    bad_difficulty = client.get("/api/v1/routes", params={"difficulty": "extreme"})
    assert bad_difficulty.status_code == 422
    assert bad_difficulty.json()["detail"][0]["loc"][-1] == "difficulty"
