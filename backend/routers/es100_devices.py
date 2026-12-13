"""API routes for ES100 hardware ownership, unbinding, and wipe-before-transfer."""

from __future__ import annotations

from typing import Any, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from database import es100_devices as es100_db
from utils.executors import db_executor, run_blocking
from utils.other import endpoints as auth

router = APIRouter()


class Es100ClaimRequest(BaseModel):
    force_transfer: bool = Field(default=False)
    wiped_recordings: bool = Field(default=False)
    local_device_id: Optional[str] = Field(default=None, max_length=128)


def _handle_domain_error(exc: Exception) -> None:
    if isinstance(exc, es100_db.Es100BoundToOtherAccountError):
        raise HTTPException(
            status_code=409,
            detail={'code': 'bound_to_other_account', 'message': '这台手环已关联到其他账号'},
        ) from exc
    if isinstance(exc, es100_db.Es100WipeRequiredError):
        raise HTTPException(
            status_code=400,
            detail={'code': 'wipe_required_before_transfer', 'message': '换绑前请先清空手环内的录音'},
        ) from exc
    if isinstance(exc, ValueError):
        raise HTTPException(
            status_code=400,
            detail={'code': 'invalid_hardware_id', 'message': '无效的手环硬件标识'},
        ) from exc


@router.get('/v1/es100/devices', tags=['es100'])
async def list_bound_es100_devices(uid: str = Depends(auth.get_current_user_uid)) -> dict[str, Any]:
    devices = await run_blocking(db_executor, es100_db.list_user_devices, uid)
    return {'devices': devices}


@router.get('/v1/es100/devices/{hardware_id}', tags=['es100'])
async def get_es100_device_status(
    hardware_id: str,
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    try:
        return await run_blocking(db_executor, es100_db.get_device_status, uid, hardware_id)
    except ValueError as exc:
        _handle_domain_error(exc)
        raise


@router.post('/v1/es100/devices/{hardware_id}/claim', tags=['es100'])
async def claim_es100_device(
    hardware_id: str,
    body: Es100ClaimRequest,
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    try:
        return await run_blocking(
            db_executor,
            lambda: es100_db.claim_device(
                uid,
                hardware_id,
                force_transfer=body.force_transfer,
                wiped_recordings=body.wiped_recordings,
                local_device_id=body.local_device_id,
            ),
        )
    except (es100_db.Es100BoundToOtherAccountError, es100_db.Es100WipeRequiredError, ValueError) as exc:
        _handle_domain_error(exc)
        raise


@router.post('/v1/es100/devices/{hardware_id}/unbind', tags=['es100'])
async def unbind_es100_device(
    hardware_id: str,
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    try:
        return await run_blocking(db_executor, es100_db.unbind_device, uid, hardware_id)
    except (es100_db.Es100BoundToOtherAccountError, ValueError) as exc:
        _handle_domain_error(exc)
        raise
