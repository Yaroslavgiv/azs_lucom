"""End-to-end check of the isolated CI realm and application database.

Uses generated synthetic users; never target another host, realm or project.
No passwords, session IDs, authorization codes or tokens are written to logs.
"""

import base64
import hashlib
import hmac
import secrets
import ssl
import struct
import subprocess
import time
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
from uuid import UUID

import httpx

BASE = "https://keycloak.azs.test:8443"
ISSUER = BASE + "/realms/azs-local"
API = "https://api.azs.test:8000"
REDIRECT = "com.azs.azsapp:/oauth2redirect"
WEB_REDIRECT = "https://web.azs.test:9443/"
PROTOCOL = ISSUER + "/protocol/openid-connect"
ADMIN = BASE + "/admin/realms/azs-local"


class LoginForm(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.action: str | None = None
        self.secret: str | None = None

    def handle_starttag(self, tag, attrs) -> None:
        values = dict(attrs)
        if tag == "form" and values.get("id") in {"kc-form-login", "kc-totp-settings-form"}:
            self.action = values.get("action")
        if tag == "input" and values.get("name") == "totpSecret":
            self.secret = values.get("value")


def parse_form(response: httpx.Response) -> LoginForm:
    assert response.status_code == 200
    form = LoginForm()
    form.feed(response.text)
    assert form.action and form.action.startswith(ISSUER + "/")
    return form


def follow_local(browser: httpx.Client, response: httpx.Response,
                 redirect: str = REDIRECT) -> httpx.Response:
    for _ in range(10):
        if response.status_code != 302 or response.headers["Location"].startswith(redirect):
            return response
        location = response.headers["Location"]
        assert location.startswith(ISSUER + "/")
        response = browser.get(location)
    raise AssertionError("Unexpected redirect chain")


def totp(secret: str) -> str:
    # Keycloak's setup form returns raw bytes, not its displayed Base32 encoding.
    digest = hmac.new(secret.encode(), struct.pack(">Q", int(time.time()) // 30),
                      hashlib.sha1).digest()
    offset = digest[-1] & 15
    value = int.from_bytes(digest[offset:offset + 4], "big") & 0x7FFFFFFF
    return str(value % 1000000).zfill(6)


def authorize(
    tls: ssl.SSLContext, username: str, password: str, acr: str,
    client_id: str = "azs-mobile", redirect: str = REDIRECT,
) -> dict:
    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
    state = secrets.token_urlsafe(24)
    with httpx.Client(verify=tls, trust_env=False, follow_redirects=False, timeout=10) as browser:
        response = browser.get(PROTOCOL + "/auth", params={
            "client_id": client_id, "response_type": "code", "scope": "openid",
            "redirect_uri": redirect, "state": state, "nonce": secrets.token_urlsafe(24),
            "code_challenge": challenge, "code_challenge_method": "S256", "acr_values": acr,
        })
        form = parse_form(response)
        response = follow_local(browser, browser.post(
            form.action, data={"username": username, "password": password},
        ), redirect)
        if acr == "2":
            form = parse_form(response)
            assert form.secret, "OTP enrollment must precede ACR 2"
            response = follow_local(browser, browser.post(form.action, data={
                "totpSecret": form.secret, "totp": totp(form.secret), "userLabel": "CI test",
            }), redirect)
        assert response.status_code == 302
        callback = urlsplit(response.headers["Location"])
        assert callback._replace(query="", fragment="").geturl() == redirect
        params = parse_qs(callback.query)
        assert params["state"] == [state]
        response = browser.post(PROTOCOL + "/token", data={
            "grant_type": "authorization_code", "client_id": client_id,
            "code": params["code"][0], "code_verifier": verifier, "redirect_uri": redirect,
        })
        assert response.status_code == 200, "PKCE exchange failed"
        return response.json()


def app_db(statement: str, subject: str, role: str = "specialist") -> None:
    # Explicit project/container/DB; subject validated and psql variables quoted.
    UUID(subject)
    assert role in {"specialist", "manager", "admin"}
    result = subprocess.run([
        "docker", "compose", "--env-file", ".env.local", "-p", "azs-ci-auth",
        "-f", "compose.yaml", "-f", "compose.keycloak.yaml", "exec", "-T", "db",
        "psql", "-U", "azs", "-d", "azs", "-q", "-v", "ON_ERROR_STOP=1",
        "-v", f"subject={subject}", "-v", f"role={role}",
    ], input=statement, text=True, capture_output=True, check=False)
    assert result.returncode == 0, "Synthetic CI DB operation failed"


def profile(client: httpx.Client, token: dict) -> httpx.Response:
    return client.get(API + "/api/v1/me", headers={"Authorization": "Bearer " + token["access_token"]})



def synthetic_user(admin: httpx.Client) -> tuple[str, str, str]:
    username = "ci-" + secrets.token_hex(8)
    password = secrets.token_urlsafe(32)
    response = admin.post(ADMIN + "/users", json={
        "username": username, "firstName": "Synthetic", "lastName": "Test",
        "email": username + "@example.invalid", "emailVerified": True, "enabled": True,
        "credentials": [{"type": "password", "value": password, "temporary": False}],
    })
    assert response.status_code == 201
    subject = response.headers["Location"].rsplit("/", 1)[1]
    UUID(subject)
    return username, password, subject


def check_web(admin: httpx.Client, tls: ssl.SSLContext) -> None:
    username, password, subject = synthetic_user(admin)
    try:
        with httpx.Client(verify=tls, trust_env=False, timeout=10) as api:
            token = authorize(tls, username, password, "2", "azs-web", WEB_REDIRECT)
            app_db(
                "INSERT INTO users (id, identity_subject, display_name, role_code, status) "
                "VALUES (gen_random_uuid(), :'subject', 'CI web synthetic', :'role', 'approved');",
                subject, "manager",
            )
            response = api.get(API + "/api/v1/me", headers={
                "Authorization": "Bearer " + token["access_token"],
                "Origin": WEB_REDIRECT.rstrip("/"),
            })
            assert response.status_code == 200 and response.json()["role"] == "manager"
            assert response.headers["access-control-allow-origin"] == WEB_REDIRECT.rstrip("/")
            assert admin.post(ADMIN + f"/users/{subject}/logout").status_code == 204
            assert profile(api, token).status_code == 401
    finally:
        app_db("DELETE FROM users WHERE identity_subject=:'subject';", subject)
        admin.delete(ADMIN + f"/users/{subject}")

def main() -> None:
    config = dict(line.split("=", 1) for line in Path(".env.local").read_text().splitlines())
    tls = ssl.create_default_context(cafile=".local-tls/ca.pem")
    with httpx.Client(verify=tls, trust_env=False, timeout=10) as admin:
        response = admin.post(BASE + "/realms/master/protocol/openid-connect/token", data={
            "client_id": "admin-cli", "grant_type": "password",
            "username": "azs-local-admin", "password": config["KEYCLOAK_ADMIN_PASSWORD"],
        })
        assert response.status_code == 200, "Local bootstrap admin authentication failed"
        admin.headers["Authorization"] = "Bearer " + response.json()["access_token"]
        realm = admin.get(ADMIN)
        assert realm.status_code == 200
        policy = realm.json()
        assert policy["accessTokenLifespan"] == 300
        assert policy["ssoSessionIdleTimeout"] == 1800
        assert policy["ssoSessionMaxLifespan"] == 43200
        assert policy["revokeRefreshToken"] is True
        username, password, subject = synthetic_user(admin)
        try:
            with httpx.Client(verify=tls, trust_env=False, timeout=10) as api:
                first = authorize(tls, username, password, "1")
                assert profile(api, first).status_code == 401, "Unlinked identity must not enter"
                app_db(
                    "INSERT INTO users (id, identity_subject, display_name, role_code, status) "
                    "VALUES (gen_random_uuid(), :'subject', 'CI synthetic', :'role', 'approved');",
                    subject,
                )
                assert profile(api, first).json()["role"] == "specialist"
                app_db("UPDATE users SET role_code=:'role' WHERE identity_subject=:'subject';",
                       subject, "manager")
                blocked = profile(api, first)
                assert blocked.status_code == 403 and blocked.headers["X-AZS-MFA-Required"] == "true"
                second = authorize(tls, username, password, "2")
                assert profile(api, second).json()["role"] == "manager"
                app_db("UPDATE users SET role_code=:'role' WHERE identity_subject=:'subject';",
                       subject, "admin")
                assert profile(api, second).json()["role"] == "admin"
                assert profile(api, first).status_code == 403
                app_db("UPDATE users SET status='disabled' WHERE identity_subject=:'subject';", subject)
                assert profile(api, second).status_code == 401
                app_db("UPDATE users SET status='approved' WHERE identity_subject=:'subject';", subject)
                assert profile(api, second).status_code == 200
                assert admin.post(ADMIN + f"/users/{subject}/logout").status_code == 204
                assert profile(api, second).status_code == 401
        finally:
            app_db("DELETE FROM users WHERE identity_subject=:'subject';", subject)
            admin.delete(ADMIN + f"/users/{subject}")
        check_web(admin, tls)
    print("PKCE, MFA step-up, database roles, account disable and provider logout passed")
    print("Web client PKCE, MFA, exact CORS and logout passed")


if __name__ == "__main__":
    main()
