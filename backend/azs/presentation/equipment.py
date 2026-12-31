from collections.abc import Callable
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, StringConstraints

from azs.application.equipment import (
    EquipmentCard,
    EquipmentConflict,
    EquipmentNotFound,
    Fields,
    HistoryEntry,
    RecordEvent,
    RegisterEquipment,
)
from azs.domain.access import AccessDenied, Principal
from azs.presentation.access import require_permission


def _text(max_length: int):
    return StringConstraints(
        strip_whitespace=True, min_length=1, max_length=max_length, pattern=r"^[^\x00-\x1f\x7f]+$"
    )


class EquipmentFields(BaseModel):
    model_config = ConfigDict(extra="forbid")
    category_id: UUID
    model: Annotated[str, _text(250)]
    quantity: int = Field(strict=True, ge=1, le=2147483647)
    serial_number: Annotated[str, _text(200)] | None = None
    condition: Annotated[str, _text(80)] | None = None

    def fields(self) -> Fields:
        return Fields(
            self.category_id, self.model, self.quantity, self.serial_number, self.condition
        )


class CreateBody(EquipmentFields):
    id: UUID


class UpdateBody(EquipmentFields):
    expected_version: int = Field(strict=True, ge=1)


class EventBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: UUID
    event_type: Literal["maintenance", "fault", "replacement"]
    note: Annotated[
        str,
        StringConstraints(
            strip_whitespace=True, min_length=1, max_length=2000, pattern=r"^[^\x00]+$"
        ),
    ]
    request_id: UUID | None = None
    maintenance_id: UUID | None = None


class EquipmentPage(BaseModel):
    items: list[EquipmentCard]
    total: int


class HistoryPage(BaseModel):
    items: list[HistoryEntry]
    total: int


def _run(operation):
    try:
        return operation()
    except AccessDenied:
        raise HTTPException(403) from None
    except EquipmentNotFound:
        raise HTTPException(404) from None
    except EquipmentConflict:
        raise HTTPException(409) from None


def equipment_router(register: RegisterEquipment, current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1/stations/{station_id}/equipment", tags=["equipment"])
    read = require_permission("equipment.read", current_principal)
    write = require_permission("equipment.write", current_principal)

    @router.get("", response_model=EquipmentPage)
    def items(
        station_id: UUID,
        actor: Annotated[Principal, Depends(read)],
        limit: Annotated[int, Query(ge=1, le=100)] = 50,
        offset: Annotated[int, Query(ge=0)] = 0,
    ):
        page = _run(lambda: register.items(actor, station_id, limit, offset))
        return EquipmentPage(items=page.items, total=page.total)

    @router.get("/history", response_model=HistoryPage)
    def history(
        station_id: UUID,
        actor: Annotated[Principal, Depends(read)],
        equipment_id: UUID | None = None,
        limit: Annotated[int, Query(ge=1, le=100)] = 50,
        offset: Annotated[int, Query(ge=0)] = 0,
    ):
        page = _run(lambda: register.history(actor, station_id, equipment_id, limit, offset))
        return HistoryPage(items=page.items, total=page.total)

    @router.post("", response_model=EquipmentCard, status_code=201)
    def create(station_id: UUID, body: CreateBody, actor: Annotated[Principal, Depends(write)]):
        return _run(lambda: register.save(actor, station_id, body.id, body.fields(), None))

    @router.patch("/{item_id}", response_model=EquipmentCard)
    def update(
        station_id: UUID,
        item_id: UUID,
        body: UpdateBody,
        actor: Annotated[Principal, Depends(write)],
    ):
        return _run(
            lambda: register.save(actor, station_id, item_id, body.fields(), body.expected_version)
        )

    @router.post("/{item_id}/events", response_model=HistoryEntry, status_code=201)
    def record(
        station_id: UUID,
        item_id: UUID,
        body: EventBody,
        actor: Annotated[Principal, Depends(write)],
    ):
        return _run(
            lambda: register.record(actor, station_id, item_id, RecordEvent(**body.model_dump()))
        )

    return router
