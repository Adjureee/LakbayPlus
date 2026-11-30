from typing import Annotated

from fastapi import APIRouter, Depends, Path, Query, Response, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.dependencies import require_admin
from app.db.session import get_db_session
from app.features.users.models import User
from app.features.users.schemas import (
    AdminUserDirectoryResponse,
    AdminUserItem,
    AdminUserStatusUpdate,
)
from app.features.users.service import UserService


router = APIRouter(prefix="/admin/users", tags=["admin users"])


@router.get("", response_model=AdminUserDirectoryResponse)
async def list_admin_users(
    session: Annotated[AsyncSession, Depends(get_db_session)],
    _admin: Annotated[User, Depends(require_admin)],
    search: str | None = Query(default=None, max_length=255),
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
) -> AdminUserDirectoryResponse:
    return await UserService(session).admin_directory(
        search=search, limit=limit, offset=offset
    )


@router.patch("/{user_id}", response_model=AdminUserItem)
async def update_admin_user_status(
    data: AdminUserStatusUpdate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    admin: Annotated[User, Depends(require_admin)],
    user_id: int = Path(ge=1),
) -> AdminUserItem:
    return await UserService(session).set_user_active(
        admin=admin,
        target_user_id=user_id,
        data=data,
    )


@router.delete("/{user_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_admin_user(
    session: Annotated[AsyncSession, Depends(get_db_session)],
    admin: Annotated[User, Depends(require_admin)],
    user_id: int = Path(ge=1),
) -> Response:
    await UserService(session).delete_user(
        admin=admin,
        target_user_id=user_id,
    )
    return Response(status_code=status.HTTP_204_NO_CONTENT)

