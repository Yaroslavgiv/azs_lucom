from datetime import UTC, datetime, timedelta


def deadline(created_at: datetime, minutes: int) -> datetime:
    """Continuous calendar only. The duration is measured in elapsed minutes."""
    if minutes < 1 or created_at.tzinfo is None:
        raise ValueError("Invalid contract parameters")
    return created_at.astimezone(UTC) + timedelta(minutes=minutes)


def overdue(status: str, due_at: datetime | None, now: datetime) -> bool:
    return status not in {"closed", "cancelled"} and due_at is not None and due_at < now
