"""Admin endpoints for monthly $0 price & opening hours synchronization."""

from typing import Annotated

from fastapi import APIRouter, Depends
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.dependencies import require_admin
from app.db.session import get_db_session
from app.features.catalog_sync.schemas import (
    CatalogSyncAnomalyResolveRequest,
    CatalogSyncPolicyUpdate,
    CatalogSyncRunRequest,
    CatalogSyncRunResult,
    CatalogSyncStatusResponse,
)
from app.features.catalog_sync.service import CatalogSyncService
from app.features.users.models import User

admin_router = APIRouter(prefix="/admin/catalog-sync", tags=["admin catalog sync"])


@admin_router.get(
    "",
    response_model=CatalogSyncStatusResponse,
    summary="Read monthly price/hours sync cadence and latest run summary",
)
async def get_catalog_sync_status(
    session: Annotated[AsyncSession, Depends(get_db_session)],
    admin: Annotated[User, Depends(require_admin)],
) -> CatalogSyncStatusResponse:
    _ = admin
    return await CatalogSyncService(session).get_status()


@admin_router.patch(
    "",
    response_model=CatalogSyncStatusResponse,
    summary="Update admin sync interval (default 30 days) and delta guardrails",
)
async def update_catalog_sync_policy(
    data: CatalogSyncPolicyUpdate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    admin: Annotated[User, Depends(require_admin)],
) -> CatalogSyncStatusResponse:
    return await CatalogSyncService(session).update_policy(
        data, admin_user_id=admin.user_id,
    )


@admin_router.post(
    "/run",
    response_model=CatalogSyncRunResult,
    summary="Run one-go DB-cached price/hours sync (respects interval cooldown unless force=true)",
)
async def trigger_catalog_sync(
    data: CatalogSyncRunRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    admin: Annotated[User, Depends(require_admin)],
) -> CatalogSyncRunResult:
    return await CatalogSyncService(session).run_sync(
        dry_run=data.dry_run,
        force=data.force,
        source=data.source,
        max_calls=data.max_calls,
        admin_user_id=admin.user_id,
    )


@admin_router.post(
    "/anomalies/{destination_id}",
    response_model=CatalogSyncStatusResponse,
    summary="Apply (or dismiss) a flagged catalog price anomaly for a destination",
)
async def resolve_catalog_sync_anomaly(
    destination_id: int,
    data: CatalogSyncAnomalyResolveRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    admin: Annotated[User, Depends(require_admin)],
) -> CatalogSyncStatusResponse:
    return await CatalogSyncService(session).resolve_anomaly(
        destination_id,
        action=data.action,
        override_price=data.override_price,
        admin_user_id=admin.user_id,
    )
