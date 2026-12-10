from fastapi.testclient import TestClient

from app.main import create_app


def test_health_endpoint_returns_foundation_status(monkeypatch) -> None:
    monkeypatch.setenv("DATABASE_URL", "postgresql+asyncpg://user:pass@localhost/db")
    monkeypatch.setenv("PROVIDER_USAGE_REDIS_URL", "")
    monkeypatch.setenv("RENDER_GIT_COMMIT", "")

    client = TestClient(create_app())
    response = client.get("/api/v1/health")

    assert response.status_code == 200
    assert response.json() == {
        "status": "ok",
        "app_name": "Lakbay API",
        "environment": "local",
        "api_prefix": "/api/v1",
        "timezone": "Asia/Manila",
        "claims_check_mode": "enforce",
        "version": None,
        "usage_store": "local",
    }


def test_health_says_which_deploy_runs_and_where_counters_live(monkeypatch) -> None:
    from app.core.config import get_settings

    monkeypatch.setenv("DATABASE_URL", "postgresql+asyncpg://user:pass@localhost/db")
    monkeypatch.setenv("RENDER_GIT_COMMIT", "d3eb2da9f0c1e2b3a4d5c6b7a8f9e0d1c2b3a4d5")
    monkeypatch.setenv("PROVIDER_USAGE_REDIS_URL", "redis://red-secret:6379")
    get_settings.cache_clear()
    try:
        body = TestClient(create_app()).get("/api/v1/health").json()
    finally:
        get_settings.cache_clear()

    assert body["version"] == "d3eb2da"
    assert body["usage_store"] == "shared"
    # The store's address is never shown.
    assert "red-secret" not in str(body)


def test_health_reports_the_claims_check_mode_that_is_in_effect(monkeypatch) -> None:
    from app.core.config import get_settings

    monkeypatch.setenv("DATABASE_URL", "postgresql+asyncpg://user:pass@localhost/db")
    monkeypatch.setenv("CLAIMS_CHECK_MODE", "log")
    get_settings.cache_clear()
    try:
        response = TestClient(create_app()).get("/api/v1/health")
        assert response.json()["claims_check_mode"] == "log"
    finally:
        monkeypatch.delenv("CLAIMS_CHECK_MODE")
        get_settings.cache_clear()


def test_not_found_uses_standard_error_shape(monkeypatch) -> None:
    monkeypatch.setenv("DATABASE_URL", "postgresql+asyncpg://user:pass@localhost/db")

    client = TestClient(create_app())
    response = client.get("/api/v1/missing")

    assert response.status_code == 404
    assert response.json()["error"]["code"] == "not_found"
