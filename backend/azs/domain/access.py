from dataclasses import dataclass
from uuid import UUID


class AccessDenied(Exception):
    """The authenticated principal lacks the requested permission."""


@dataclass(frozen=True)
class Principal:
    user_id: UUID
    role: str
    permissions: frozenset[str]
    active: bool
    management_ids: frozenset[UUID] = frozenset()
    department_ids: frozenset[UUID] = frozenset()

    def require(self, permission: str) -> None:
        if not self.active or permission not in self.permissions:
            raise AccessDenied()

    def require_scope(
        self, permission: str, resource_id: UUID, allowed_ids: frozenset[UUID]
    ) -> None:
        self.require(permission)
        if resource_id not in allowed_ids:
            raise AccessDenied()
