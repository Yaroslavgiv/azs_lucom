from datetime import date, datetime
from zoneinfo import ZoneInfo


def period(instant: datetime, zone: ZoneInfo) -> date:
    if instant.tzinfo is None:
        raise ValueError("An aware timestamp is required")
    return instant.astimezone(zone).date().replace(day=1)


def marker_color(*, missed: bool, late: bool, critical: bool, completed: bool) -> str:
    if missed or late or critical:
        return "red"
    return "green" if completed else "yellow"
