from dataclasses import asdict
from typing import cast
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import func, select
from sqlalchemy.engine import Engine
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from azs.application.administration import (
    AdministrationConflict,
    AdministrationNotFound,
    ContractTerms,
    ContractView,
    ReferenceChange,
    ReferenceCreate,
    ReferenceSummary,
    RoleCode,
    UserChange,
    UserStatus,
    UserSummary,
)
from azs.application.organization import Page
from azs.domain.access import AccessDenied, Principal
from azs.infrastructure.contracts import contract_query, describe
from azs.infrastructure.models import (
    AuditEvent,
    ContractRule,
    CrewMember,
    ReferenceValue,
    User,
    UserScope,
)


def _user(row: User) -> UserSummary:
    return UserSummary(row.id, row.display_name, cast(RoleCode, row.role_code),
                       cast(UserStatus, row.status), row.version)


def _reference(row: ReferenceValue) -> ReferenceSummary:
    return ReferenceSummary(row.id, row.kind, row.code, row.name, row.revision, row.active, row.version)


def _values(value: UserSummary | ReferenceSummary) -> dict:
    result = asdict(value)
    result["id"] = str(value.id)
    return result


def _audit(session: Session, actor: Principal, action: str, entity_type: str,
           before: UserSummary | ReferenceSummary | None,
           after: UserSummary | ReferenceSummary) -> None:
    session.add(AuditEvent(
        actor_id=actor.user_id, entity_type=entity_type, entity_id=after.id, action=action,
        old_values=_values(before) if before else None, new_values=_values(after),
    ))


def _check_admin(session: Session, actor: Principal) -> None:
    if actor.role != "admin":
        raise AccessDenied()
    # Lock the approved admins in a consistent order, preventing concurrent admin lockout.
    admins = set(session.scalars(select(User.id).where(
        User.role_code == "admin", User.status == "approved"
    ).order_by(User.id).with_for_update()))
    if actor.user_id not in admins:
        raise AccessDenied()


class SqlAlchemyAdministrationRepository:
    def __init__(self, engine: Engine, zone: ZoneInfo | None = None) -> None:
        self._zone = zone or ZoneInfo("UTC")
        self._engine = engine

    def users(self, actor: Principal, limit: int, offset: int) -> Page[UserSummary]:
        with Session(self._engine) as session:
            _check_admin(session, actor)
            total = session.scalar(select(func.count(User.id))) or 0
            rows = session.scalars(select(User).order_by(User.display_name, User.id)
                                   .limit(limit).offset(offset))
            return Page([_user(row) for row in rows], total)

    def update_user(self, actor: Principal, user_id: UUID, change: UserChange) -> UserSummary:
        with Session(self._engine) as session, session.begin():
            _check_admin(session, actor)
            if actor.user_id == user_id:
                raise AdministrationConflict()  # No self-lockout or self-grant.
            target = session.get(User, user_id, with_for_update=True)
            if target is None:
                raise AdministrationNotFound()
            if target.version != change.expected_version:
                raise AdministrationConflict()
            if target.role_code == change.role and target.status == change.status:
                return _user(target)
            if target.role_code != change.role:
                # Do not silently restore obsolete scopes or memberships after a later promotion.
                has_scope = session.scalar(select(UserScope.id).where(
                    UserScope.user_id == user_id
                ).limit(1))
                has_membership = session.scalar(select(CrewMember.id).where(
                    CrewMember.user_id == user_id, CrewMember.active.is_(True)
                ).limit(1))
                if has_scope is not None or has_membership is not None:
                    raise AdministrationConflict()
            before = _user(target)
            target.role_code = change.role
            target.status = change.status
            target.updated_by = actor.user_id
            session.flush()
            after = _user(target)
            _audit(session, actor, "user.update_access", "user", before, after)
            return after

    def references(
        self, actor: Principal, kind: str | None, limit: int, offset: int,
    ) -> Page[ReferenceSummary]:
        query = select(ReferenceValue).where(ReferenceValue.active.is_(True))
        if kind is not None:
            query = query.where(ReferenceValue.kind == kind)
        with Session(self._engine) as session:
            total = session.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = session.scalars(query.order_by(
                ReferenceValue.kind, ReferenceValue.sort_order, ReferenceValue.code
            ).limit(limit).offset(offset))
            return Page([_reference(row) for row in rows], total)

    def create_reference(self, actor: Principal, command: ReferenceCreate) -> ReferenceSummary:
        try:
            with Session(self._engine) as session, session.begin():
                _check_admin(session, actor)
                if session.scalar(select(ReferenceValue.id).where(
                    ReferenceValue.kind == command.kind, ReferenceValue.code == command.code
                ).limit(1)) is not None:
                    raise AdministrationConflict()
                row = ReferenceValue(
                    kind=command.kind, code=command.code, name=command.name,
                    created_by=actor.user_id, updated_by=actor.user_id,
                )
                session.add(row)
                session.flush()
                result = _reference(row)
                _audit(session, actor, "reference.create", "reference", None, result)
                return result
        except IntegrityError:
            raise AdministrationConflict() from None

    def revise_reference(
        self, actor: Principal, reference_id: UUID, change: ReferenceChange,
    ) -> ReferenceSummary:
        try:
            with Session(self._engine) as session, session.begin():
                _check_admin(session, actor)
                row = session.get(ReferenceValue, reference_id, with_for_update=True)
                if row is None:
                    raise AdministrationNotFound()
                if not row.active or row.version != change.expected_version:
                    raise AdministrationConflict()
                if row.name == change.name:
                    return _reference(row)
                before = _reference(row)
                row.active = False
                row.updated_by = actor.user_id
                session.flush()
                new = ReferenceValue(
                    kind=row.kind, code=row.code, name=change.name,
                    revision=row.revision + 1, sort_order=row.sort_order,
                    created_by=actor.user_id, updated_by=actor.user_id,
                )
                session.add(new)
                session.flush()
                after = _reference(new)
                _audit(session, actor, "reference.revise", "reference", before, after)
                return after
        except IntegrityError:
            raise AdministrationConflict() from None

    def archive_reference(
        self, actor: Principal, reference_id: UUID, expected_version: int,
    ) -> ReferenceSummary:
        with Session(self._engine) as session, session.begin():
            _check_admin(session, actor)
            row = session.get(ReferenceValue, reference_id, with_for_update=True)
            if row is None:
                raise AdministrationNotFound()
            if row.version != expected_version or not row.active:
                raise AdministrationConflict()
            before = _reference(row)
            row.active = False
            row.updated_by = actor.user_id
            session.flush()
            after = _reference(row)
            _audit(session, actor, "reference.archive", "reference", before, after)
            return after

    def contracts(self, category_id: UUID, limit: int, offset: int) -> Page[ContractView]:
        with Session(self._engine) as session:
            category = session.get(ReferenceValue, category_id)
            if category is None or category.kind != "request_category":
                raise AdministrationNotFound()
            query = contract_query(category.code)
            total = session.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = session.scalars(query.order_by(
                ContractRule.effective_from.desc(), ContractRule.id
            ).limit(limit).offset(offset))
            return Page([describe(row) for row in rows], total)

    def publish(self, actor: Principal, category_id: UUID, terms: ContractTerms) -> ContractView:
        with Session(self._engine) as session, session.begin():
            _check_admin(session, actor)
            category = session.get(ReferenceValue, category_id, with_for_update=True)
            if category is None or not category.active or category.kind != "request_category":
                raise AdministrationNotFound()
            today = session.scalar(select(func.clock_timestamp())).astimezone(self._zone).date()
            if terms.effective_from < today:
                raise AdministrationConflict()
            prior = session.scalar(contract_query(category.code).order_by(
                ContractRule.effective_from.desc()
            ).limit(1).with_for_update(of=ContractRule))
            before = None
            if prior is not None:
                describe(prior)
                if (prior.effective_from >= terms.effective_from or
                    (prior.effective_to and prior.effective_to > terms.effective_from)):
                    raise AdministrationConflict()
                if prior.effective_to is None:
                    prior.effective_to = terms.effective_from
                    prior.updated_by = actor.user_id
                    before = {"previous_rule":str(prior.id), "effective_to":None}
            rule = ContractRule(category_id=category_id, contract_version=terms.contract_version,
                                duration_minutes=terms.duration_minutes,
                                effective_from=terms.effective_from,calendar={"mode":"continuous"},
                                condition={"start":"created_at","critical":terms.critical},
                                created_by=actor.user_id,updated_by=actor.user_id)
            session.add(rule)
            session.flush()
            session.add(AuditEvent(actor_id=actor.user_id, entity_type="contract_rule",
                entity_id=rule.id, action="contract.publish", old_values=before,
                new_values={**asdict(terms),"effective_from":terms.effective_from.isoformat(),
                            "category_id":str(category_id),"calendar":"continuous","start":"created_at"}))
            return describe(rule)
