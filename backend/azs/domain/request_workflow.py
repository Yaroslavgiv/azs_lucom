from dataclasses import dataclass


class InvalidTransition(Exception):
    pass


@dataclass(frozen=True)
class Transition:
    role: str
    source: str
    action: str
    target: str
    requires_text: bool = False


_RULES = (
    Transition("specialist", "new", "start", "in_progress"),
    Transition("specialist", "returned", "start", "in_progress"),
    Transition("specialist", "in_progress", "submit", "review", True),
    Transition("manager", "review", "accept", "closed"),
    Transition("manager", "review", "return", "returned", True),
    Transition("manager", "new", "cancel", "cancelled", True),
    Transition("manager", "assignment_exception", "cancel", "cancelled", True),
)


def next_status(role: str, source: str, action: str, text: str | None) -> str:
    if action == "comment" and role in {"specialist", "manager"}:
        if source not in {"closed", "cancelled"} and text and text.strip():
            return source
        raise InvalidTransition()
    for rule in _RULES:
        if (role, source, action) == (rule.role, rule.source, rule.action):
            if rule.requires_text and not (text and text.strip()):
                raise InvalidTransition()
            return rule.target
    raise InvalidTransition()
