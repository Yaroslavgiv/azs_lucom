from typing import Protocol

from azs.domain.health import Readiness, ServiceStatus


class DatabaseProbe(Protocol):
    def is_available(self) -> bool: ...


class CheckReadiness:
    def __init__(self, database: DatabaseProbe) -> None:
        self._database = database

    def execute(self) -> Readiness:
        status = ServiceStatus.OK if self._database.is_available() else ServiceStatus.UNAVAILABLE
        return Readiness(status=status)
