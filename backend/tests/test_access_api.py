from uuid import uuid4

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from azs.application.access import Authenticate, AuthenticationFailed, VerifiedIdentity
from azs.domain.access import Principal
from azs.presentation.access import access_router, principal_dependency


class Verifier:
    def verify(self, token: str) -> VerifiedIdentity:
        if token not in {"one", "two"}:
            raise AuthenticationFailed()
        return VerifiedIdentity("issuer", "subject", "2" if token == "two" else "1")


class Repository:
    def __init__(self, role):
        self.principal = Principal(uuid4(), role, frozenset({"profile.read"}), True)

    def find(self, identity):
        return self.principal


@pytest.mark.parametrize("role", ["specialist", "manager", "admin"])
def test_profile_permissions_mfa_and_revocation(role):
    repository = Repository(role)
    app = FastAPI()
    app.include_router(access_router(principal_dependency(Authenticate(Verifier(), repository))))
    with TestClient(app) as client:
        assert client.get("/api/v1/me").status_code == 401
        assert client.get("/api/v1/me", headers={"Authorization": "Bearer invalid"}).status_code == 401
        response = client.get("/api/v1/me", headers={"Authorization": "Bearer one", "X-Role": "admin"})
        if role == "specialist":
            assert response.status_code == 200 and response.json()["role"] == role
        else:
            assert response.status_code == 403
            assert response.headers["X-AZS-MFA-Required"] == "true"
        response = client.get("/api/v1/me", headers={"Authorization": "Bearer two"})
        assert response.status_code == 200 and response.json()["role"] == role
        repository.principal = Principal(uuid4(), role, frozenset(), True)
        assert client.get("/api/v1/me", headers={"Authorization": "Bearer two"}).status_code == 403
        repository.principal = None
        assert client.get("/api/v1/me", headers={"Authorization": "Bearer two"}).status_code == 401


def test_unconfigured_auth_fails_closed():
    app = FastAPI()
    app.include_router(access_router(principal_dependency(None)))
    with TestClient(app) as client:
        assert client.get("/api/v1/me", headers={"Authorization": "Bearer two"}).status_code == 401
