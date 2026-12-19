import ssl
from urllib.parse import urlsplit

import httpx
import jwt

from azs.application.access import AuthenticationFailed, VerifiedIdentity


class OidcVerifier:
    def __init__(
        self, issuer: str, audience: str, client_id: str, client_secret: str,
        *, authorized_party: str = "azs-mobile", ca_file: str | None = None,
        web_enabled: bool = False,
    ) -> None:
        parsed = urlsplit(issuer)
        if (
            parsed.scheme != "https" or not parsed.hostname or parsed.username
            or parsed.password or parsed.query or parsed.fragment
        ):
            raise ValueError("A fixed HTTPS issuer is required")
        self._issuer = issuer.rstrip("/")
        self._audience = audience
        self._client_id = client_id
        self._client_secret = client_secret
        self._authorized_parties = {authorized_party}
        if web_enabled:
            self._authorized_parties.add("azs-web")
        self._endpoint = self._issuer + "/protocol/openid-connect/token/introspect"
        self._tls = ssl.create_default_context(cafile=ca_file)
        self._keys = jwt.PyJWKClient(
            self._issuer + "/protocol/openid-connect/certs", timeout=3,
            ssl_context=self._tls,
        )

    def verify(self, token: str) -> VerifiedIdentity:
        try:
            if len(token) > 16384:
                raise AuthenticationFailed()
            key = self._keys.get_signing_key_from_jwt(token)
            claims = jwt.decode(
                token, key.key, algorithms=["RS256"], issuer=self._issuer,
                audience=self._audience,
                options={"require": ["exp", "iat", "sub", "iss", "aud", "sid", "acr"]},
            )
            ttl = claims["exp"] - claims["iat"]
            if (
                claims.get("typ") != "Bearer" or not 0 < ttl <= 300
                or claims.get("azp") not in self._authorized_parties
                or (claims.get("azp") == "azs-web" and claims["acr"] != "2")
                or not isinstance(claims["sid"], str) or not claims["sid"]
                or not isinstance(claims["sub"], str) or not 0 < len(claims["sub"]) <= 255
                or claims["acr"] not in {"1", "2"}
            ):
                raise AuthenticationFailed()
            response = httpx.post(
                self._endpoint,
                data={"token": token, "token_type_hint": "access_token"},
                auth=(self._client_id, self._client_secret),
                timeout=3, verify=self._tls, follow_redirects=False, trust_env=False,
            )
            response.raise_for_status()
            status = response.json()
            if (
                status.get("active") is not True or status.get("sub") != claims["sub"]
                or ("sid" in status and status["sid"] != claims["sid"])
            ):
                raise AuthenticationFailed()
            return VerifiedIdentity(self._issuer, claims["sub"], claims["acr"])
        except (jwt.PyJWTError, httpx.HTTPError, ValueError, TypeError, AttributeError):
            raise AuthenticationFailed() from None
