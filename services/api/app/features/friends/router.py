from typing import Annotated

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.dependencies import get_current_user
from app.db.session import get_db_session
from app.features.friends.schemas import (
    FriendListItem,
    FriendRequestCreate,
    FriendRequestItem,
    FriendSearchResult,
    FriendUserSummary,
    RequestDirection,
)
from app.features.friends.service import FriendService
from app.features.users.models import User

router = APIRouter(prefix="/friends", tags=["friends"])


@router.get("/search", response_model=list[FriendSearchResult], summary="Find travelers with friendship state")
async def search_travelers(
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
    q: Annotated[str, Query(max_length=60)] = "",
) -> list[FriendSearchResult]:
    return await FriendService(session).search_travelers(user=current_user, query=q)


@router.get("", response_model=list[FriendListItem], summary="List accepted friends")
async def list_friends(
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
    q: Annotated[str | None, Query(max_length=60)] = None,
) -> list[FriendListItem]:
    return await FriendService(session).list_friends(user=current_user, query=q)


@router.get("/requests", response_model=list[FriendRequestItem], summary="List pending friend requests")
async def list_friend_requests(
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
    direction: RequestDirection = "incoming",
) -> list[FriendRequestItem]:
    return await FriendService(session).list_requests(
        user=current_user,
        direction=direction,
    )


@router.post(
    "/requests",
    response_model=FriendRequestItem | FriendListItem,
    status_code=status.HTTP_201_CREATED,
    summary="Send a friend request",
)
async def send_friend_request(
    data: FriendRequestCreate,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> FriendRequestItem | FriendListItem:
    return await FriendService(session).send_request(user=current_user, data=data)


@router.post(
    "/requests/{friendship_id}/accept",
    response_model=FriendListItem,
    summary="Accept an incoming friend request",
)
async def accept_friend_request(
    friendship_id: int,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> FriendListItem:
    return await FriendService(session).accept_request(
        user=current_user,
        friendship_id=friendship_id,
    )


@router.post(
    "/requests/{friendship_id}/decline",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Decline an incoming friend request",
)
async def decline_friend_request(
    friendship_id: int,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> None:
    await FriendService(session).decline_request(
        user=current_user,
        friendship_id=friendship_id,
    )


@router.delete(
    "/requests/{friendship_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Cancel an outgoing friend request",
)
async def cancel_friend_request(
    friendship_id: int,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> None:
    await FriendService(session).cancel_request(
        user=current_user,
        friendship_id=friendship_id,
    )


@router.delete(
    "/{friend_user_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Unfriend a connected traveler",
)
async def unfriend_traveler(
    friend_user_id: int,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> None:
    await FriendService(session).unfriend(
        user=current_user,
        friend_user_id=friend_user_id,
    )


@router.get(
    "/{target_user_id}/mutual",
    response_model=list[FriendUserSummary],
    summary="List mutual friends with another traveler",
)
async def list_mutual_friends(
    target_user_id: int,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> list[FriendUserSummary]:
    return await FriendService(session).list_mutual_friends(
        user=current_user,
        target_user_id=target_user_id,
    )
