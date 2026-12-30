from zoneinfo import ZoneInfo

from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from azs.application.administration import AdministrationConflict, ContractView
from azs.application.requests import RequestConflict
from azs.domain.contracts import deadline
from azs.infrastructure.models import ContractRule, ReferenceValue, Request


def contract_query(code: str):
    # A rename creates a new category revision but preserves its business code.
    return (
        select(ContractRule)
        .join(ReferenceValue, ReferenceValue.id == ContractRule.category_id)
        .where(ReferenceValue.kind == "request_category", ReferenceValue.code == code)
    )


def describe(rule: ContractRule) -> ContractView:
    if (
        rule.calendar != {"mode": "continuous"}
        or not isinstance(rule.condition, dict)
        or set(rule.condition) != {"start", "critical"}
        or rule.condition["start"] != "created_at"
        or not isinstance(rule.condition["critical"], bool)
    ):
        raise AdministrationConflict()
    return ContractView(
        rule.contract_version,
        rule.effective_from,
        rule.duration_minutes,
        rule.condition["critical"],
        rule.id,
        rule.effective_to,
    )


def apply_terms(session: Session, request: Request, code: str, zone: ZoneInfo) -> None:
    created_at = session.scalar(select(func.clock_timestamp()))
    request.created_at = created_at
    day = created_at.astimezone(zone).date()
    rules = session.scalars(
        contract_query(code)
        .where(
            ContractRule.effective_from <= day,
            or_(ContractRule.effective_to.is_(None), ContractRule.effective_to > day),
        )
        .limit(2)
    ).all()
    if not rules:
        return
    if len(rules) != 1:
        raise RequestConflict()
    try:
        terms = describe(rules[0])
    except AdministrationConflict:
        raise RequestConflict() from None
    request.contract_rule_id = terms.id
    request.due_at = deadline(created_at, terms.duration_minutes)
    request.critical = terms.critical
