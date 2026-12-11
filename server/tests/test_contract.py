"""HTTP contract tests matching the Flutter client's expectations."""

from conftest import auth, login


def test_session_login_check_logout_and_revocation(client):
    token = login(client)

    check = client.get("/api/v1/session", headers=auth(token))
    assert check.status_code == 200
    assert check.json()["user_id"] == "walker-one"
    assert 0 < check.json()["expires_in"] <= 3600

    logout = client.delete("/api/v1/session", headers=auth(token))
    assert logout.status_code == 204
    assert logout.content == b""

    revoked = client.get("/api/v1/session", headers=auth(token))
    assert revoked.status_code == 401
    assert revoked.json()["detail"]["code"] == "invalid_token"


def test_login_rejects_bad_credentials(client):
    response = client.post(
        "/api/v1/session",
        json={"username": "walker-one", "password": "wrong"},
    )
    assert response.status_code == 401
    assert response.json() == {
        "detail": {"code": "invalid_credentials", "message": "Неверное имя пользователя или пароль"}
    }


def test_all_owner_scoped_endpoints_require_bearer(client):
    checks = [
        client.get("/api/v1/session"),
        client.get("/api/v1/routes"),
        client.post("/api/v1/routes", json={"title": "A", "district": "B", "difficulty": "easy"}),
        client.get("/api/v1/routes/market-secrets"),
        client.patch("/api/v1/routes/market-secrets", json={"title": "A"}),
        client.delete("/api/v1/routes/market-secrets"),
        client.get("/api/v1/routes/market-secrets/progress"),
        client.put("/api/v1/routes/market-secrets/progress/market-gate"),
        client.get("/api/v1/routes/market-secrets/snapshot"),
        client.get("/api/v1/routes/market-secrets/map"),
    ]
    assert [response.status_code for response in checks] == [401] * len(checks)
    assert all(response.json()["detail"]["code"] == "invalid_token" for response in checks)
    assert all(response.headers.get("www-authenticate") == "Bearer" for response in checks)


def test_expired_token_is_unauthorized(client, server):
    _, db_path = server
    from conftest import expire_token

    token = login(client)
    expire_token(db_path, token)
    response = client.get("/api/v1/routes", headers=auth(token))
    assert response.status_code == 401
    assert response.json()["detail"]["code"] == "invalid_token"


def test_catalog_pagination_and_seed_shape(client, headers):
    first = client.get("/api/v1/routes", headers=headers, params={"limit": 2})
    assert first.status_code == 200
    assert [item["id"] for item in first.json()["items"]] == ["courtyard-signs", "market-secrets"]
    assert first.json()["next_offset"] == 2

    second = client.get("/api/v1/routes", headers=headers, params={"limit": 2, "offset": 2})
    assert [item["id"] for item in second.json()["items"]] == ["tram-trail"]
    assert second.json()["next_offset"] is None

    detail = client.get("/api/v1/routes/market-secrets", headers=headers)
    assert detail.status_code == 200
    body = detail.json()
    assert body["title"] == "Секреты старого рынка"
    assert body["district"] == "Торговые ряды"
    assert body["difficulty"] == "medium"
    assert body["estimated_minutes"] == 25
    assert [(cp["id"], cp["position"]) for cp in body["checkpoints"]] == [
        ("market-gate", 1),
        ("market-rows", 2),
    ]
    assert not any("latitude" in cp or "longitude" in cp for cp in body["checkpoints"])


def test_catalog_search_and_filters(client, headers):
    response = client.get("/api/v1/routes", headers=headers, params={"q": "рынка", "limit": 10})
    assert [item["id"] for item in response.json()["items"]] == ["market-secrets"]

    response = client.get(
        "/api/v1/routes",
        headers=headers,
        params={"q": "депо", "search_in": "title_or_district", "limit": 10},
    )
    assert [item["id"] for item in response.json()["items"]] == ["tram-trail"]

    response = client.get("/api/v1/routes", headers=headers, params={"difficulty": "easy", "limit": 10})
    assert [item["id"] for item in response.json()["items"]] == ["courtyard-signs"]

    response = client.get("/api/v1/routes", headers=headers, params={"q": "нет такого", "limit": 10})
    assert response.json() == {"items": [], "next_offset": None}


def test_owner_scoped_catalog_isolation(client, headers, walker_two_headers):
    one = client.get("/api/v1/routes", headers=headers, params={"limit": 20}).json()["items"]
    two = client.get("/api/v1/routes", headers=walker_two_headers, params={"limit": 20}).json()["items"]
    assert {item["id"] for item in one} == {"courtyard-signs", "market-secrets", "tram-trail"}
    assert {item["id"] for item in two} == {"river-letters", "north-lookouts", "arcade-passages"}

    for endpoint in (
        "/api/v1/routes/market-secrets",
        "/api/v1/routes/market-secrets/progress",
        "/api/v1/routes/market-secrets/snapshot",
        "/api/v1/routes/market-secrets/map",
    ):
        response = client.get(endpoint, headers=walker_two_headers)
        assert response.status_code == 404

    patch = client.patch("/api/v1/routes/market-secrets", headers=walker_two_headers, json={"title": "Чужой"})
    delete = client.delete("/api/v1/routes/market-secrets", headers=walker_two_headers)
    assert patch.status_code == 404
    assert delete.status_code == 404


def test_route_crud_location_and_explicit_null_patch(client, headers):
    create = client.post(
        "/api/v1/routes",
        headers=headers,
        json={"title": "Новый маршрут", "district": "Центр", "difficulty": "easy", "estimated_minutes": 15},
    )
    assert create.status_code == 201
    assert create.headers["location"].startswith("/api/v1/routes/")
    created = create.json()
    assert created["checkpoints"] == []
    assert created["estimated_minutes"] == 15

    patch = client.patch(
        create.headers["location"],
        headers=headers,
        json={"district": "Север", "estimated_minutes": None},
    )
    assert patch.status_code == 200
    assert patch.json()["title"] == "Новый маршрут"
    assert patch.json()["district"] == "Север"
    assert patch.json()["estimated_minutes"] is None

    delete = client.delete(create.headers["location"], headers=headers)
    assert delete.status_code == 204
    assert delete.content == b""
    missing = client.get(create.headers["location"], headers=headers)
    assert missing.status_code == 404
    assert missing.json()["detail"]["code"] == "route_not_found"


def test_route_validation_and_hard_route_rule(client, headers):
    missing = client.post("/api/v1/routes", headers=headers, json={"title": "A"})
    assert missing.status_code == 422
    assert isinstance(missing.json()["detail"], list)
    assert missing.json()["detail"][0]["loc"][:2] == ["body", "district"]

    blank = client.post(
        "/api/v1/routes",
        headers=headers,
        json={"title": "   ", "district": "Центр", "difficulty": "easy"},
    )
    assert blank.status_code == 422
    assert isinstance(blank.json()["detail"], list)

    hard = client.post(
        "/api/v1/routes",
        headers=headers,
        json={"title": "Hard", "district": "Hills", "difficulty": "hard", "estimated_minutes": 20},
    )
    assert hard.status_code == 422
    assert hard.json() == {
        "detail": [
            {
                "loc": ["body", "estimated_minutes"],
                "msg": "для сложного маршрута нужно не менее 30 минут",
                "type": "value_error",
            }
        ]
    }

    hard_ok = client.post(
        "/api/v1/routes",
        headers=headers,
        json={"title": "Hard", "district": "Hills", "difficulty": "hard", "estimated_minutes": 30},
    )
    assert hard_ok.status_code == 201
    downgrade = client.patch(hard_ok.headers["location"], headers=headers, json={"estimated_minutes": 29})
    assert downgrade.status_code == 422
    assert downgrade.json()["detail"][0]["loc"] == ["body", "estimated_minutes"]


def test_progress_ordered_marking_conflict_and_idempotent_repeat(client, headers):
    initial = client.get("/api/v1/routes/market-secrets/progress", headers=headers)
    assert initial.status_code == 200
    assert initial.json() == {
        "route_id": "market-secrets",
        "completed_checkpoint_ids": [],
        "completed_count": 0,
        "total_count": 2,
        "next_checkpoint_id": "market-gate",
        "updated_at": None,
    }

    conflict = client.put("/api/v1/routes/market-secrets/progress/market-rows", headers=headers)
    assert conflict.status_code == 409
    detail = conflict.json()["detail"]
    assert detail["code"] == "checkpoint_order_conflict"
    assert detail["details"]["expected_checkpoint_id"] == "market-gate"
    assert detail["details"]["progress"]["next_checkpoint_id"] == "market-gate"

    first = client.put("/api/v1/routes/market-secrets/progress/market-gate", headers=headers)
    assert first.status_code == 200
    assert first.json()["completed_checkpoint_ids"] == ["market-gate"]
    assert first.json()["next_checkpoint_id"] == "market-rows"
    first_updated_at = first.json()["updated_at"]
    assert first_updated_at

    repeat = client.put("/api/v1/routes/market-secrets/progress/market-gate", headers=headers)
    assert repeat.status_code == 200
    assert repeat.json() == first.json()
    assert repeat.json()["updated_at"] == first_updated_at

    second = client.put("/api/v1/routes/market-secrets/progress/market-rows", headers=headers)
    assert second.status_code == 200
    assert second.json()["completed_checkpoint_ids"] == ["market-gate", "market-rows"]
    assert second.json()["completed_count"] == 2
    assert second.json()["next_checkpoint_id"] is None


def test_progress_unknown_checkpoint_and_empty_route(client, headers):
    unknown = client.put("/api/v1/routes/market-secrets/progress/no-such-point", headers=headers)
    assert unknown.status_code == 404
    assert unknown.json()["detail"]["code"] == "checkpoint_not_found"

    empty = client.get("/api/v1/routes/courtyard-signs/progress", headers=headers)
    assert empty.status_code == 200
    assert empty.json()["total_count"] == 0
    assert empty.json()["next_checkpoint_id"] is None


def test_snapshot_shape_and_consistency(client, headers):
    response = client.get("/api/v1/routes/market-secrets/snapshot", headers=headers)
    assert response.status_code == 200
    body = response.json()
    assert sorted(body) == ["progress", "route"]
    assert body["route"]["id"] == body["progress"]["route_id"]
    ordered = [cp["id"] for cp in sorted(body["route"]["checkpoints"], key=lambda cp: cp["position"])]
    unfinished = [cp_id for cp_id in ordered if cp_id not in body["progress"]["completed_checkpoint_ids"]]
    assert body["progress"]["next_checkpoint_id"] == unfinished[0]


def test_map_geojson_and_missing_map(client, headers):
    response = client.get("/api/v1/routes/market-secrets/map", headers=headers)
    assert response.status_code == 200
    body = response.json()
    assert body["type"] == "FeatureCollection"
    line = body["features"][0]
    assert line["id"] == "market-secrets"
    assert line["properties"] == {"id": "market-secrets", "kind": "route", "title": "Секреты старого рынка"}
    assert line["geometry"]["type"] == "LineString"
    assert line["geometry"]["coordinates"] == [[30.3298, 59.9312], [30.3311, 59.9317], [30.3324, 59.9322]]

    points = body["features"][1:]
    assert [point["id"] for point in points] == ["market-gate", "market-rows"]
    assert points[0]["geometry"] == {"type": "Point", "coordinates": [30.3298, 59.9312]}
    assert points[0]["properties"] == {
        "id": "market-gate",
        "kind": "checkpoint",
        "title": "Ворота старого рынка",
        "position": 1,
    }

    missing = client.get("/api/v1/routes/courtyard-signs/map", headers=headers)
    assert missing.status_code == 404
    assert missing.json()["detail"]["code"] == "map_not_found"


def test_query_validation_errors_are_fastapi_lists(client, headers):
    response = client.get("/api/v1/routes", headers=headers, params={"limit": 0})
    assert response.status_code == 422
    assert isinstance(response.json()["detail"], list)
    assert response.json()["detail"][0]["loc"] == ["query", "limit"]

    response = client.get("/api/v1/routes", headers=headers, params={"search_in": "district"})
    assert response.status_code == 422
    assert isinstance(response.json()["detail"], list)


def test_invalid_difficulty_filter_is_a_validation_error(client, headers):
    response = client.get("/api/v1/routes", headers=headers, params={"difficulty": "impossible"})
    assert response.status_code == 422
    assert isinstance(response.json()["detail"], list)
    assert response.json()["detail"][0]["loc"] == ["query", "difficulty"]

def test_patch_rejects_explicit_null_for_non_nullable_fields(client, headers):
    response = client.patch("/api/v1/routes/market-secrets", headers=headers, json={"title": None})
    assert response.status_code == 422
    assert isinstance(response.json()["detail"], list)
    assert response.json()["detail"][0]["loc"] == ["body", "title"]

    response = client.patch("/api/v1/routes/market-secrets", headers=headers, json={"difficulty": None})
    assert response.status_code == 422
    assert response.json()["detail"][0]["loc"] == ["body", "difficulty"]
