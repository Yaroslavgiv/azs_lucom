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
        for _ in range(90):
            try:
                ready = client.get(f"{API}/api/v1/health/ready")
                discovery = client.get(f"{ISSUER}/.well-known/openid-configuration")
                if ready.status_code == discovery.status_code == 200:
                    break
            except httpx.HTTPError:
                pass
            time.sleep(2)
        else:
            raise RuntimeError("Local stack did not start")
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
