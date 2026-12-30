from datetime import UTC, date, datetime, timedelta
from itertools import product
from zoneinfo import ZoneInfo

import pytest

from azs.domain.maintenance import marker_color, period


@pytest.mark.parametrize("missed,late,critical,completed", list(product([True, False], repeat=4)))
def test_marker_priority(missed, late, critical, completed):
    result = marker_color(missed=missed, late=late, critical=critical, completed=completed)
    if missed or late or critical:
        assert result == "red"
    else:
        assert result == ("green" if completed else "yellow")


def test_year_boundary_in_business_zone():
    zone = ZoneInfo("Europe/Moscow")
    boundary = datetime(2026, 12, 31, 21, tzinfo=UTC)
    assert period(boundary - timedelta(microseconds=1), zone) == date(2026, 12, 1)
    assert period(boundary, zone) == date(2027, 1, 1)
