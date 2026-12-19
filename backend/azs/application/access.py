from dataclasses import dataclass
from typing import Protocol

from azs.domain.access import Principal


class AuthenticationFailed(Exception):
    """Credentials are invalid, revoked or not linked to an active account."""


class MfaRequired(Exception):
    """The authenticated account requires a stronger authentication context."""


@dataclass(frozen=True)
class VerifiedIdentity:
    issuer: str
    subject: str
    acr: str = "1"


class IdentityVerifier(Protocol):
    def verify(self, token: str) -> VerifiedIdentity: ...


class PrincipalRepository(Protocol):
    def find(self, identity: VerifiedIdentity) -> Principal | None: ...


class Authenticate:
    def __init__(self, verifier: IdentityVerifier, repository: PrincipalRepository) -> None:
        self._verifier = verifier
        self._repository = repository

    def execute(self, token: str) -> Principal:
        if not token:
            raise AuthenticationFailed()
        identity = self._verifier.verify(token)
        principal = self._repository.find(identity)
        if principal is None or not principal.active:
            raise AuthenticationFailed()
        if principal.role not in {"specialist", "manager", "admin"}:
            raise AuthenticationFailed()
        if principal.role in {"manager", "admin"} and identity.acr != "2":
            raise MfaRequired()
        return principal
