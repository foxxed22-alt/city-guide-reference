import os
import time

import pytest
from fastapi.testclient import TestClient

# The exported uvicorn object is lazy, so importing create_app has no filesystem side effects.
os.environ.setdefault("QUEST_WALKER_ONE_PASSWORD", "one-test-password")
os.environ.setdefault("QUEST_WALKER_TWO_PASSWORD", "two-test-password")

from app import create_app  # noqa: E402
from db import connect_database  # noqa: E402
from security import token_digest  # noqa: E402


@pytest.fixture()
def server(tmp_path):
    db_path = tmp_path / "city-quest.db"
    app = create_app(database_path=db_path, token_ttl_seconds=3600)
    return app, db_path


@pytest.fixture()
def client(server):
    app, _ = server
    with TestClient(app) as test_client:
        yield test_client


def login(client: TestClient, username="walker-one", password="one-test-password") -> str:
    response = client.post("/api/v1/session", json={"username": username, "password": password})
    assert response.status_code == 200, response.text
    return response.json()["access_token"]


def auth(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture()
def token(client):
    return login(client)


@pytest.fixture()
def headers(token):
    return auth(token)


@pytest.fixture()
def walker_two_headers(client):
    return auth(login(client, "walker-two", "two-test-password"))


def expire_token(db_path, token: str) -> None:
    conn = connect_database(db_path)
    try:
        conn.execute(
            "UPDATE sessions SET expires_at = ? WHERE token_hash = ?",
            (time.time() - 1, token_digest(token)),
        )
    finally:
        conn.close()
