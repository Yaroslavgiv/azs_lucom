from uuid import uuid4

import pytest

from azs.application.access import Authenticate, AuthenticationFailed, VerifiedIdentity
from azs.domain.access import AccessDenied, Principal


class Verifier:
    def verify(self, token: str) -> VerifiedIdentity:
        if token != "valid":
            raise AuthenticationFailed()
        return VerifiedIdentity("issuer", "subject")


class Repository:
    def __init__(self, principal: Principal | None) -> None:
        self.principal = principal

    def find(self, identity: VerifiedIdentity) -> Principal | None:
        assert identity == VerifiedIdentity("issuer", "subject")
        return self.principal


@pytest.fixture
def principal() -> Principal:
    return Principal(uuid4(), "specialist", frozenset({"station.read"}), True)


def test_authenticated_principal(principal: Principal) -> None:
    assert Authenticate(Verifier(), Repository(principal)).execute("valid") == principal


@pytest.mark.parametrize("token", ["", "invalid"])
def test_invalid_token(token: str, principal: Principal) -> None:
    with pytest.raises(AuthenticationFailed):
        Authenticate(Verifier(), Repository(principal)).execute(token)


def test_unknown_identity() -> None:
    with pytest.raises(AuthenticationFailed):
        Authenticate(Verifier(), Repository(None)).execute("valid")


def test_disabled_identity() -> None:
    disabled = Principal(uuid4(), "admin", frozenset({"station.read"}), False)
    with pytest.raises(AuthenticationFailed):
        Authenticate(Verifier(), Repository(disabled)).execute("valid")
    with pytest.raises(AccessDenied):
        disabled.require("station.read")


def test_permission_and_scope(principal: Principal) -> None:
    station = uuid4()
    principal.require_scope("station.read", station, frozenset({station}))
    with pytest.raises(AccessDenied):
        principal.require_scope("station.read", uuid4(), frozenset({station}))
    with pytest.raises(AccessDenied):
        principal.require_scope("station.write", station, frozenset({station}))
