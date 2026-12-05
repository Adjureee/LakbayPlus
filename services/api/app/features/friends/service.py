from datetime import UTC, datetime

from fastapi import status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.exceptions import LakbayAPIError
from app.features.friends.models import Friendship
from app.features.friends.repository import FriendRepository, canonical_pair
from app.features.friends.schemas import (
    FriendListItem,
    FriendRequestCreate,
    FriendRequestItem,
    FriendSearchResult,
    FriendUserSummary,
    FriendshipStatus,
    RequestDirection,
    TravelerPublicProfile,
)
from app.features.notifications.service import NotificationService
from app.features.users.models import User
from app.features.users.repository import UserRepository
from app.features.users.service import _user_search_limiter
from app.features.users.usernames import normalize_username


def _user_summary(user: User) -> FriendUserSummary:
    return FriendUserSummary(
        user_id=user.user_id,
        full_name=user.full_name,
        username=user.username,
        avatar_url=user.avatar_url,
        cover_url=user.cover_url,
        headline=user.headline,
        location=user.location,
    )


def _relationship_status(
    caller_id: int,
    row: Friendship | None,
) -> tuple[FriendshipStatus, int | None]:
    if row is None or row.status == "declined":
        return "none", None
    if row.status == "accepted":
        return "friends", row.friendship_id
    if row.requester_user_id == caller_id:
        return "outgoing_pending", row.friendship_id
    return "incoming_pending", row.friendship_id


class FriendService:
    def __init__(self, session: AsyncSession) -> None:
        self.session = session
        self.friends = FriendRepository(session)
        self.users = UserRepository(session)
        self.notifications = NotificationService(session)

    async def search_travelers(
        self,
        *,
        user: User,
        query: str,
    ) -> list[FriendSearchResult]:
        cleaned = query.strip().lstrip("@").strip()
        if len(cleaned) < 2:
            return []
        _user_search_limiter.reserve(
            f"user-search:{user.user_id}",
            limit=30,
            code="user_search_rate_limited",
            message="Too many searches. Please try again shortly.",
        )
        found = await self.users.search_by_username_or_name(
            query=cleaned,
            exclude_user_id=user.user_id,
            limit=12,
        )
        ids = [item.user_id for item in found]
        pair_map = await self.friends.get_pair_map(user.user_id, ids)
        mutuals = await self.friends.mutual_counts(
            caller_id=user.user_id,
            target_ids=ids,
        )
        return [
            FriendSearchResult(
                user_id=item.user_id,
                username=item.username or "",
                full_name=item.full_name,
                avatar_url=item.avatar_url,
                headline=item.headline,
                location=item.location,
                friendship_status=_relationship_status(user.user_id, pair_map.get(item.user_id))[0],
                friendship_id=_relationship_status(user.user_id, pair_map.get(item.user_id))[1],
                mutual_friends_count=mutuals.get(item.user_id, 0),
            )
            for item in found
        ]

    async def list_friends(
        self,
        *,
        user: User,
        query: str | None = None,
    ) -> list[FriendListItem]:
        pairs = await self.friends.list_accepted_friends(
            user_id=user.user_id,
            query=query,
        )
        ids = [other.user_id for _, other in pairs]
        mutuals = await self.friends.mutual_counts(caller_id=user.user_id, target_ids=ids)
        shared = await self.friends.shared_trips_counts(caller_id=user.user_id, target_ids=ids)
        return [
            FriendListItem(
                friendship_id=row.friendship_id,
                user_id=other.user_id,
                full_name=other.full_name,
                username=other.username,
                avatar_url=other.avatar_url,
                cover_url=other.cover_url,
                headline=other.headline,
                location=other.location,
                mutual_friends_count=mutuals.get(other.user_id, 0),
                shared_trips_count=shared.get(other.user_id, 0),
                friends_since=row.responded_at or row.updated_at or row.created_at,
            )
            for row, other in pairs
        ]

    async def list_requests(
        self,
        *,
        user: User,
        direction: RequestDirection = "incoming",
    ) -> list[FriendRequestItem]:
        rows = await self.friends.list_requests(
            user_id=user.user_id,
            direction=direction,
        )
        ids = [other.user_id for _, _, other in rows]
        mutuals = await self.friends.mutual_counts(caller_id=user.user_id, target_ids=ids)
        return [
            FriendRequestItem(
                friendship_id=row.friendship_id,
                direction=req_dir,  # type: ignore[arg-type]
                other_user=_user_summary(other),
                mutual_friends_count=mutuals.get(other.user_id, 0),
                created_at=row.created_at,
            )
            for row, req_dir, other in rows
        ]

    async def send_request(
        self,
        *,
        user: User,
        data: FriendRequestCreate,
    ) -> FriendRequestItem | FriendListItem:
        if data.target_user_id is not None:
            target = await self.users.get_by_id(data.target_user_id)
        else:
            target = await self.users.get_by_username(
                normalize_username(data.username or "")
            )
        if target is None or not target.is_active:
            raise LakbayAPIError(
                "Traveler account was not found.",
                code="traveler_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        if target.user_id == user.user_id:
            raise LakbayAPIError(
                "You cannot send a friend request to yourself.",
                code="cannot_befriend_self",
                status_code=status.HTTP_400_BAD_REQUEST,
            )

        existing = await self.friends.get_pair(user.user_id, target.user_id)
        now = datetime.now(UTC)
        if existing is not None:
            if existing.status == "accepted":
                raise LakbayAPIError(
                    "You are already friends.",
                    code="already_friends",
                    status_code=status.HTTP_409_CONFLICT,
                )
            if existing.status == "pending":
                if existing.requester_user_id == user.user_id:
                    raise LakbayAPIError(
                        "Friend request already sent.",
                        code="friend_request_already_sent",
                        status_code=status.HTTP_409_CONFLICT,
                    )
                # Mutual desire: accept the pending incoming request immediately!
                existing.status = "accepted"
                existing.responded_at = now
                await self.session.flush()
                await self.notifications.notify_friend_accepted(
                    actor=user,
                    recipient_user_id=target.user_id,
                    friendship_id=existing.friendship_id,
                )
                await self.session.commit()
                await self.session.refresh(existing)
                mutual = (await self.friends.mutual_counts(caller_id=user.user_id, target_ids=[target.user_id])).get(target.user_id, 0)
                shared = (await self.friends.shared_trips_counts(caller_id=user.user_id, target_ids=[target.user_id])).get(target.user_id, 0)
                return FriendListItem(
                    friendship_id=existing.friendship_id,
                    user_id=target.user_id,
                    full_name=target.full_name,
                    username=target.username,
                    avatar_url=target.avatar_url,
                    cover_url=target.cover_url,
                    headline=target.headline,
                    location=target.location,
                    mutual_friends_count=mutual,
                    shared_trips_count=shared,
                    friends_since=existing.responded_at,
                )
            # Re-open a previously declined pair cleanly.
            existing.requester_user_id = user.user_id
            existing.addressee_user_id = target.user_id
            existing.status = "pending"
            existing.responded_at = None
            row = existing
        else:
            low, high = canonical_pair(user.user_id, target.user_id)
            row = Friendship(
                user_low_id=low,
                user_high_id=high,
                requester_user_id=user.user_id,
                addressee_user_id=target.user_id,
                status="pending",
            )
            self.session.add(row)

        await self.session.flush()
        await self.notifications.notify_friend_request(
            actor=user,
            recipient_user_id=target.user_id,
            friendship_id=row.friendship_id,
        )
        await self.session.commit()
        await self.session.refresh(row)
        mutual = (await self.friends.mutual_counts(caller_id=user.user_id, target_ids=[target.user_id])).get(target.user_id, 0)
        return FriendRequestItem(
            friendship_id=row.friendship_id,
            direction="outgoing",
            other_user=_user_summary(target),
            mutual_friends_count=mutual,
            created_at=row.created_at,
        )

    async def accept_request(
        self,
        *,
        user: User,
        friendship_id: int,
    ) -> FriendListItem:
        row = await self.friends.get_by_id(friendship_id)
        if row is None or row.status != "pending":
            raise LakbayAPIError(
                "Friend request is no longer pending.",
                code="friend_request_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        if row.addressee_user_id != user.user_id:
            raise LakbayAPIError(
                "Only the recipient can accept this friend request.",
                code="forbidden",
                status_code=status.HTTP_403_FORBIDDEN,
            )
        row.status = "accepted"
        row.responded_at = datetime.now(UTC)
        await self.session.flush()
        other = row.requester or await self.users.get_by_id(row.requester_user_id)
        await self.notifications.notify_friend_accepted(
            actor=user,
            recipient_user_id=row.requester_user_id,
            friendship_id=row.friendship_id,
        )
        await self.session.commit()
        await self.session.refresh(row)
        assert other is not None
        mutual = (await self.friends.mutual_counts(caller_id=user.user_id, target_ids=[other.user_id])).get(other.user_id, 0)
        shared = (await self.friends.shared_trips_counts(caller_id=user.user_id, target_ids=[other.user_id])).get(other.user_id, 0)
        return FriendListItem(
            friendship_id=row.friendship_id,
            user_id=other.user_id,
            full_name=other.full_name,
            username=other.username,
            avatar_url=other.avatar_url,
            cover_url=other.cover_url,
            headline=other.headline,
            location=other.location,
            mutual_friends_count=mutual,
            shared_trips_count=shared,
            friends_since=row.responded_at,
        )

    async def decline_request(self, *, user: User, friendship_id: int) -> None:
        row = await self.friends.get_by_id(friendship_id)
        if row is None or row.status != "pending":
            raise LakbayAPIError(
                "Friend request is no longer pending.",
                code="friend_request_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        if row.addressee_user_id != user.user_id:
            raise LakbayAPIError(
                "Only the recipient can decline this friend request.",
                code="forbidden",
                status_code=status.HTTP_403_FORBIDDEN,
            )
        row.status = "declined"
        row.responded_at = datetime.now(UTC)
        await self.session.commit()

    async def cancel_request(self, *, user: User, friendship_id: int) -> None:
        row = await self.friends.get_by_id(friendship_id)
        if row is None or row.status != "pending":
            raise LakbayAPIError(
                "Friend request is no longer pending.",
                code="friend_request_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        if row.requester_user_id != user.user_id:
            raise LakbayAPIError(
                "Only the sender can cancel this friend request.",
                code="forbidden",
                status_code=status.HTTP_403_FORBIDDEN,
            )
        await self.friends.delete_pair(row)
        await self.session.commit()

    async def unfriend(self, *, user: User, friend_user_id: int) -> None:
        row = await self.friends.get_pair(user.user_id, friend_user_id)
        if row is None or row.status != "accepted":
            raise LakbayAPIError(
                "You are not friends with this traveler.",
                code="friendship_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        await self.friends.delete_pair(row)
        await self.session.commit()

    async def list_mutual_friends(
        self,
        *,
        user: User,
        target_user_id: int,
    ) -> list[FriendUserSummary]:
        target = await self.users.get_by_id(target_user_id)
        if target is None or not target.is_active:
            raise LakbayAPIError(
                "Traveler account was not found.",
                code="traveler_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        mine = await self.friends.list_accepted_friend_ids(user.user_id)
        theirs = await self.friends.list_accepted_friend_ids(target_user_id)
        mutual_ids = sorted((mine & theirs) - {user.user_id, target_user_id})
        summaries: list[FriendUserSummary] = []
        for uid in mutual_ids[:25]:
            friend_user = await self.users.get_by_id(uid)
            if friend_user is not None and friend_user.is_active:
                summaries.append(_user_summary(friend_user))
        summaries.sort(key=lambda s: s.full_name.lower())
        return summaries

    async def get_public_profile(
        self,
        *,
        user: User,
        target_user_id: int,
    ) -> TravelerPublicProfile:
        target = await self.users.get_by_id(target_user_id)
        if target is None or not target.is_active:
            raise LakbayAPIError(
                "Traveler account was not found.",
                code="traveler_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        pair = (
            None
            if target.user_id == user.user_id
            else await self.friends.get_pair(user.user_id, target.user_id)
        )
        rel_status, rel_id = _relationship_status(user.user_id, pair)
        target_friends = await self.friends.list_accepted_friend_ids(target.user_id)
        if target.user_id == user.user_id:
            mutual_count = 0
            shared_count = 0
        else:
            caller_friends = await self.friends.list_accepted_friend_ids(user.user_id)
            mutual_count = len((caller_friends & target_friends) - {user.user_id, target.user_id})
            shared_count = (
                await self.friends.shared_trips_counts(
                    caller_id=user.user_id,
                    target_ids=[target.user_id],
                )
            ).get(target.user_id, 0)
        return TravelerPublicProfile(
            user_id=target.user_id,
            full_name=target.full_name,
            username=target.username,
            avatar_url=target.avatar_url,
            cover_url=target.cover_url,
            headline=target.headline,
            location=target.location,
            friendship_status=rel_status,
            friendship_id=rel_id,
            friends_count=len(target_friends),
            mutual_friends_count=mutual_count,
            shared_trips_count=shared_count,
        )
