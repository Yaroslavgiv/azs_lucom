from urllib.parse import urlsplit

import httpx
import jwt

from azs.application.access import AuthenticationFailed, VerifiedIdentity


class OidcVerifier:
    def __init__(
        self, issuer: str, audience: str, client_id: str, client_secret: str
    ) -> None:
        parsed = urlsplit(issuer)
        if parsed.scheme != "https" or not parsed.hostname:
            raise ValueError("HTTPS issuer required")
        self._issuer = issuer.rstrip("/")
        self._audience = audience
        self._client_id = client_id
        self._client_secret = client_secret
        self._endpoint = self._issuer + "/protocol/openid-connect/token/introspect"
        self._keys = jwt.PyJWKClient(
            self._issuer + "/protocol/openid-connect/certs", timeout=3
        )

    def verify(self, token: str) -> VerifiedIdentity:
        try:
            if len(token) > 16384:
                raise AuthenticationFailed()
            key = self._keys.get_signing_key_from_jwt(token)
            claims = jwt.decode(
                token,
                key.key,
                algorithms=["RS256"],
                issuer=self._issuer,
                audience=self._audience,
                options={"require": ["exp", "iat", "sub", "iss", "aud"]},
            )
            if claims.get("typ") != "Bearer" or claims["exp"] - claims["iat"] > 300:
                raise AuthenticationFailed()
            response = httpx.post(
                self._endpoint,
                data={"token": token, "token_type_hint": "access_token"},
                auth=(self._client_id, self._client_secret),
                timeout=3,
                follow_redirects=False,
            )
            response.raise_for_status()
            status = response.json()
            if status.get("active") is not True or status.get("sub") != claims["sub"]:
                raise AuthenticationFailed()
            return VerifiedIdentity(self._issuer, claims["sub"])
        except (jwt.PyJWTError, httpx.HTTPError, ValueError, TypeError, AttributeError):
            raise AuthenticationFailed() from None
