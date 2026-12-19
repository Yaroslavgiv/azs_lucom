"""Real local TLS/realm/API smoke test (synthetic identities only)."""
import ssl
import time
from pathlib import Path

import httpx

ISSUER = "https://keycloak.azs.test:8443/realms/azs-local"
API = "https://api.azs.test:8000"


def main() -> None:
    config = ssl.create_default_context(cafile=str(Path(".local-tls/ca.pem")))
    with httpx.Client(verify=config, trust_env=False, timeout=5) as client:
        ready_status = discovery_status = "not attempted"
        for attempt in range(90):
            try:
                ready = client.get(f"{API}/api/v1/health/ready")
                ready_status = str(ready.status_code)
            except httpx.HTTPError as error:
                ready_status = type(error).__name__
            try:
                discovery = client.get(f"{ISSUER}/.well-known/openid-configuration")
                discovery_status = str(discovery.status_code)
            except httpx.HTTPError as error:
                discovery_status = type(error).__name__
            if ready_status == discovery_status == "200":
                break
            if attempt % 10 == 0:
                print(f"Waiting: API={ready_status}; Keycloak={discovery_status}", flush=True)
            time.sleep(2)
        else:
            raise RuntimeError(f"Local stack did not start: API={ready_status}; IdP={discovery_status}")
        metadata = discovery.json()
        assert metadata["issuer"] == ISSUER
        assert "S256" in metadata["code_challenge_methods_supported"]
        assert client.get(metadata["jwks_uri"]).json()["keys"]
        assert client.get(f"{API}/api/v1/me").status_code == 401
        assert client.get(
            f"{API}/api/v1/me", headers={"Authorization": "Bearer invalid"}
        ).status_code == 401
        # A public client must not allow the password grant.
        response = client.post(metadata["token_endpoint"], data={
            "grant_type": "password", "client_id": "azs-mobile",
            "username": "synthetic", "password": "not-a-real-password",
        })
        assert response.status_code == 400
        assert response.json()["error"] == "unauthorized_client"
        print("TLS, discovery, JWKS and unauthenticated API smoke passed")


if __name__ == "__main__":
    main()
