from dataclasses import dataclass
from enum import StrEnum


class ServiceStatus(StrEnum):
    OK = "ok"
    UNAVAILABLE = "unavailable"


@dataclass(frozen=True, slots=True)
class Readiness:
    status: ServiceStatus
