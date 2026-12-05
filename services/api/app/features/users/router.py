from typing import Annotated

from fastapi import APIRouter, Depends, File, Query, Response, UploadFile, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.dependencies import get_current_user
from app.db.session import get_db_session
from app.features.friends.schemas import TravelerPublicProfile
from app.features.friends.service import FriendService
from app.features.users.models import User
from app.features.users.schemas import UserResponse, UserSearchItem, UserUpdateRequest
from app.features.users.service import UserService
from app.integrations.storage.client import CloudinaryStorageClient, get_storage_client


router = APIRouter(prefix="/users", tags=["users"])


@router.get("/me", response_model=UserResponse, summary="Get current user")
async def get_me(
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> UserResponse:
    return await UserService(session).get_me(current_user)


@router.delete(
    "/me",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Soft-delete current user account",
    description=(
        "Deactivates the current user's account, clears personal profile fields, "
        "and revokes active refresh tokens."
    ),
)
async def delete_me(
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> Response:
    await UserService(session).delete_me(user=current_user)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get(
    "/{user_id}/profile",
    response_model=TravelerPublicProfile,
    summary="View another traveler's Facebook-style public profile card",
)
async def get_traveler_profile(
    user_id: int,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> TravelerPublicProfile:
    return await FriendService(session).get_public_profile(
        user=current_user,
        target_user_id=user_id,
    )


@router.get(
    "/search",
    response_model=list[UserSearchItem],
    summary="Find travelers to invite",
    description=(
        "Protected endpoint that finds active travelers by the start of their "
        "username or name. Results never include email addresses, and the "
        "caller is never listed. Fewer than 2 characters returns nothing."
    ),
)
async def search_users(
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
    q: Annotated[str, Query(max_length=60)] = "",
) -> list[UserSearchItem]:
    return await UserService(session).search(user=current_user, query=q)


@router.patch("/me", response_model=UserResponse, summary="Update current user")
async def update_me(
    data: UserUpdateRequest,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> UserResponse:
    return await UserService(session).update_me(user=current_user, data=data)


@router.post(
    "/me/cover",
    response_model=UserResponse,
    summary="Upload current user's profile cover photo",
    description=(
        "Uploads one validated image to Cloudinary and saves its secure URL as "
        "the current user's profile banner."
    ),
)
async def upload_my_cover(
    file: Annotated[UploadFile, File(...)],
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
    storage_client: Annotated[CloudinaryStorageClient, Depends(get_storage_client)],
) -> UserResponse:
    return await UserService(session, storage_client=storage_client).upload_cover(
        user=current_user,
        file=file,
    )


@router.delete(
    "/me/cover",
    response_model=UserResponse,
    summary="Remove current user's profile cover photo",
)
async def remove_my_cover(
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> UserResponse:
    return await UserService(session).remove_cover(user=current_user)


@router.post(
    "/me/avatar",
    response_model=UserResponse,
    summary="Upload current user's profile photo",
    description=(
        "Uploads one validated image to Cloudinary and saves its secure URL to "
        "the current user's profile."
    ),
)
async def upload_my_avatar(
    file: Annotated[UploadFile, File(...)],
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
    storage_client: Annotated[CloudinaryStorageClient, Depends(get_storage_client)],
) -> UserResponse:
    return await UserService(session, storage_client=storage_client).upload_avatar(
        user=current_user,
        file=file,
    )
