from datetime import UTC, datetime, timedelta
from types import SimpleNamespace
from unittest.mock import Mock

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa

from azs.application.access import AuthenticationFailed, VerifiedIdentity
from azs.infrastructure.oidc import OidcVerifier

ISSUER = "https://keycloak.azs.test:8443/realms/azs-local"


@pytest.fixture
def signed_token(monkeypatch):
    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    verifier = OidcVerifier(ISSUER, "azs-api", "azs-api", "test-only")
    monkeypatch.setattr(verifier._keys, "get_signing_key_from_jwt",
                        lambda _: SimpleNamespace(key=private_key.public_key()))
    now = datetime.now(UTC)
    claims = {
        "sub": "synthetic", "sid": "synthetic-session", "iss": ISSUER,
        "aud": "azs-api", "azp": "azs-mobile", "typ": "Bearer", "acr": "2",
        "iat": now, "exp": now + timedelta(minutes=5),
        "realm_access": {"roles": ["admin"]},
    }
    status = Mock(return_value=httpx.Response(
        200, json={"active": True, "sub": "synthetic", "sid": "synthetic-session"},
        request=httpx.Request("POST", ISSUER),
    ))
    monkeypatch.setattr(httpx, "post", status)

    def sign(**overrides):
        return jwt.encode(claims | overrides, private_key, algorithm="RS256")

    return verifier, sign, status


def test_signed_token_and_online_introspection(signed_token):
    verifier, sign, status = signed_token
    assert verifier.verify(sign()) == VerifiedIdentity(ISSUER, "synthetic", "2")
    assert status.call_args.kwargs["follow_redirects"] is False
    assert status.call_args.kwargs["trust_env"] is False


@pytest.mark.parametrize("overrides", [
    {"iss": "https://wrong.test"}, {"aud": "wrong"}, {"azp": "other"},
    {"typ": "ID"}, {"acr": "0"}, {"sub": ""}, {"sid": ""},
    {"exp": datetime.now(UTC) - timedelta(minutes=1)},
    {"exp": datetime.now(UTC) + timedelta(hours=1)},
])
def test_bad_claims_fail_before_introspection(signed_token, overrides):
    verifier, sign, status = signed_token
    with pytest.raises(AuthenticationFailed):
        verifier.verify(sign(**overrides))
    status.assert_not_called()


@pytest.mark.parametrize("payload", [
    {"active": False}, {"active": True, "sub": "different"},
    {"active": True, "sub": "synthetic", "sid": "different"}, [],
])
def test_revoked_or_mismatch_denied(signed_token, payload):
    verifier, sign, response = signed_token
    response.return_value = httpx.Response(
        200, json=payload, request=httpx.Request("POST", ISSUER)
    )
    with pytest.raises(AuthenticationFailed):
        verifier.verify(sign())


def test_unavailable_idp_fails_closed(signed_token):
    verifier, sign, response = signed_token
    response.side_effect = httpx.ConnectError("unavailable")
    with pytest.raises(AuthenticationFailed):
        verifier.verify(sign())


def test_web_client_requires_explicit_enable_and_mfa(signed_token):
    verifier, sign, status = signed_token
    with pytest.raises(AuthenticationFailed):
        verifier.verify(sign(azp="azs-web"))
    status.assert_not_called()
    verifier._authorized_parties.add("azs-web")
    with pytest.raises(AuthenticationFailed):
        verifier.verify(sign(azp="azs-web", acr="1"))
    status.assert_not_called()
    assert verifier.verify(sign(azp="azs-web")) == VerifiedIdentity(ISSUER, "synthetic", "2")
