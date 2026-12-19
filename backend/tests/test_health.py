import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError
from sqlalchemy import create_engine, text

from azs.application.health import CheckReadiness
from azs.domain.health import ServiceStatus
from azs.infrastructure.config import Settings
from azs.infrastructure.database import SqlAlchemyDatabaseProbe, TransactionManager
from azs.main import create_app


class FakeProbe:
    def __init__(self, available: bool) -> None:
        self.available = available

    def is_available(self) -> bool:
        return self.available


def settings(**overrides) -> Settings:
    return Settings(
        database_url="postgresql+psycopg://test:dummy@localhost/test",
        **overrides,
    )


@pytest.mark.parametrize("available,expected", [(True, ServiceStatus.OK), (False, ServiceStatus.UNAVAILABLE)])
def test_readiness_use_case(available, expected):
    assert CheckReadiness(FakeProbe(available)).execute().status == expected


@pytest.mark.parametrize("available,code", [(True, 200), (False, 503)])
def test_health_api(available, code):
    with TestClient(create_app(settings(), FakeProbe(available))) as client:
        live = client.get("/api/v1/health/live")
        ready = client.get("/api/v1/health/ready")
        assert live.status_code == 200
        assert ready.status_code == code
        assert ready.json() == {"status": "ok" if available else "unavailable"}
        assert ready.headers["X-Correlation-ID"]
        assert ready.headers["Cache-Control"] == "no-store"


def test_openapi_and_default_deny_data_routes():
    with TestClient(create_app(settings(environment="test", docs_enabled=True), FakeProbe(True))) as client:
        schema = client.get("/openapi.json").json()
        assert "/api/v1/health/ready" in schema["paths"]
        assert "503" in schema["paths"]["/api/v1/health/ready"]["get"]["responses"]
        denied = client.get("/api/v1/users")
        assert denied.status_code == 404
        assert denied.json()["code"] == "http_404"
        assert denied.json()["correlation_id"] == denied.headers["X-Correlation-ID"]


def test_production_docs_disabled_even_if_requested():
    with TestClient(create_app(settings(environment="production", docs_enabled=True), FakeProbe(True))) as client:
        assert client.get("/docs").status_code == 404
        assert client.get("/openapi.json").status_code == 404


def test_bad_database_url_rejected():
    with pytest.raises(ValidationError):
        Settings(database_url="sqlite:///test.db")


def test_transaction_commit_and_rollback():
    engine = create_engine("sqlite://")
    try:
        with engine.begin() as conn:
            conn.execute(text("CREATE TABLE sample (id INTEGER PRIMARY KEY)"))
        manager = TransactionManager(engine)
        with manager.begin() as session:
            session.execute(text("INSERT INTO sample VALUES (1)"))
        with pytest.raises(RuntimeError), manager.begin() as session:
            session.execute(text("INSERT INTO sample VALUES (2)"))
            raise RuntimeError("abort")
        with engine.connect() as conn:
            assert conn.execute(text("SELECT id FROM sample")).scalars().all() == [1]
        assert SqlAlchemyDatabaseProbe(engine).is_available()
    finally:
        engine.dispose()


def test_unexpected_error_is_redacted(caplog):
    class BrokenProbe:
        def is_available(self) -> bool:
            raise RuntimeError("sensitive-test-value")

    with TestClient(create_app(settings(), BrokenProbe())) as client:
        response = client.get("/api/v1/health/ready")
    assert response.status_code == 500
    assert response.json() == {
        "code": "internal_error",
        "correlation_id": response.headers["X-Correlation-ID"],
    }
    assert response.headers["Cache-Control"] == "no-store"
    assert "sensitive-test-value" not in response.text
    assert "sensitive-test-value" not in caplog.text


def test_invalid_connection_url_is_redacted():
    with pytest.raises(ValidationError) as error:
        Settings(database_url="postgresql+psycopg://user:sensitive-test-value@localhost:bad/test")
    assert "sensitive-test-value" not in str(error.value)


def test_cors_is_exact_and_opt_in():
    origin = "https://web.azs.test:9443"
    config = settings(web_origin=origin, oidc_issuer="https://keycloak.azs.test:8443/realms/local",
                      oidc_client_secret="test-only")
    with TestClient(create_app(config, FakeProbe(True))) as client:
        for sender, expected in [(origin, 200), ("https://attacker.test", 400)]:
            response = client.options("/api/v1/profile", headers={
                "Origin": sender, "Access-Control-Request-Method": "GET",
                "Access-Control-Request-Headers": "authorization",
            })
            assert response.status_code == expected
            assert response.headers.get("access-control-allow-origin") == (
                origin if expected == 200 else None
            )
            assert "access-control-allow-credentials" not in response.headers
    with TestClient(create_app(settings(), FakeProbe(True))) as client:
        assert client.get("/api/v1/health/live", headers={
            "Origin": origin,
        }).headers.get("access-control-allow-origin") is None


@pytest.mark.parametrize("origin", ["*", "http://web.azs.test", "https://web.azs.test/",
                                    "https://web.azs.test/path", "https://*.test"])
def test_wildcard_or_inexact_web_origin_rejected(origin):
    with pytest.raises(ValidationError):
        settings(web_origin=origin, oidc_issuer="https://keycloak.azs.test", oidc_client_secret="test")
