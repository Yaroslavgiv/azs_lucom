from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

from azs.domain.contracts import deadline, overdue


def test_elapsed_time_and_deadline_boundary():
    created = datetime(2026, 3, 29, 1, 30, tzinfo=ZoneInfo("Europe/Berlin"))
    due = deadline(created, 120)
    assert due == datetime(2026, 3, 29, 2, 30, tzinfo=UTC)
    assert not overdue("new", due, due)
    later = due + timedelta(microseconds=1)
    assert overdue("review", due, later)
    assert not overdue("closed", due, later)
    assert not overdue("cancelled", due, later)
    assert not overdue("in_progress", None, later)
