import pytest

from azs.domain.request_workflow import InvalidTransition, next_status


@pytest.mark.parametrize("role,status,action,value", [
    ("manager", "new", "accept", None),
    ("specialist", "review", "accept", None),
    ("specialist", "in_progress", "submit", None),
    ("manager", "review", "return", " "),
    ("manager", "closed", "comment", "text"),
    ("specialist", "assignment_exception", "start", None),
])
def test_invalid_transition(role, status, action, value):
    with pytest.raises(InvalidTransition):
        next_status(role, status, action, value)


def test_exception_can_only_be_cancelled_with_reason():
    assert next_status("manager", "assignment_exception", "cancel", "No assignment") == "cancelled"
    with pytest.raises(InvalidTransition):
        next_status("manager", "assignment_exception", "cancel", None)
