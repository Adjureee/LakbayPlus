from collections import defaultdict

from sqlalchemy import and_, delete, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.features.friends.models import Friendship
from app.features.trips.models import TripMember
from app.features.users.models import User


def canonical_pair(user_a: int, user_b: int) -> tuple[int, int]:
    return (user_a, user_b) if user_a < user_b else (user_b, user_a)


class FriendRepository:
    def __init__(self, session: AsyncSession) -> None:
        self.session = session

    async def get_by_id(self, friendship_id: int) -> Friendship | None:
        return (
            await self.session.execute(
                select(Friendship).where(Friendship.friendship_id == friendship_id)
            )
        ).scalar_one_or_none()

    async def get_pair(self, user_a: int, user_b: int) -> Friendship | None:
        low, high = canonical_pair(user_a, user_b)
        return (
            await self.session.execute(
                select(Friendship).where(
                    Friendship.user_low_id == low,
                    Friendship.user_high_id == high,
                )
            )
        ).scalar_one_or_none()

    async def get_pair_map(
        self, caller_id: int, other_ids: list[int]
    ) -> dict[int, Friendship]:
        if not other_ids:
            return {}
        rows = (
            await self.session.scalars(
                select(Friendship).where(
                    or_(
                        and_(
                            Friendship.user_low_id == caller_id,
                            Friendship.user_high_id.in_(other_ids),
                        ),
                        and_(
                            Friendship.user_high_id == caller_id,
                            Friendship.user_low_id.in_(other_ids),
                        ),
                    )
                )
            )
        ).all()
        mapping: dict[int, Friendship] = {}
        for row in rows:
            other = (
                row.user_high_id
                if row.user_low_id == caller_id
                else row.user_low_id
            )
            mapping[other] = row
        return mapping

    async def list_accepted_friend_ids(self, user_id: int) -> set[int]:
        rows = (
            await self.session.execute(
                select(Friendship.user_low_id, Friendship.user_high_id).where(
                    Friendship.status == "accepted",
                    or_(
                        Friendship.user_low_id == user_id,
                        Friendship.user_high_id == user_id,
                    ),
                )
            )
        ).all()
        return {
            high if low == user_id else low
            for low, high in rows
        }

    async def list_accepted_friends(
        self,
        *,
        user_id: int,
        query: str | None = None,
    ) -> list[tuple[Friendship, User]]:
        stmt = select(Friendship).where(
            Friendship.status == "accepted",
            or_(
                Friendship.user_low_id == user_id,
                Friendship.user_high_id == user_id,
            ),
        )
        rows = list((await self.session.scalars(stmt)).all())
        results: list[tuple[Friendship, User]] = []
        needle = (query or "").strip().lstrip("@").lower()
        for row in rows:
            other = (
                row.addressee
                if row.requester_user_id == user_id
                else row.requester
            )
            if other is None or not other.is_active:
                continue
            if needle:
                name_match = needle in other.full_name.lower()
                user_match = needle in (other.username or "").lower()
                if not name_match and not user_match:
                    continue
            results.append((row, other))
        results.sort(key=lambda pair: pair[1].full_name.lower())
        return results

    async def list_requests(
        self,
        *,
        user_id: int,
        direction: str,
    ) -> list[tuple[Friendship, str, User]]:
        conditions = [Friendship.status == "pending"]
        if direction == "incoming":
            conditions.append(Friendship.addressee_user_id == user_id)
        elif direction == "outgoing":
            conditions.append(Friendship.requester_user_id == user_id)
        else:
            conditions.append(
                or_(
                    Friendship.addressee_user_id == user_id,
                    Friendship.requester_user_id == user_id,
                )
            )
        rows = list(
            (
                await self.session.scalars(
                    select(Friendship)
                    .where(*conditions)
                    .order_by(Friendship.created_at.desc())
                )
            ).all()
        )
        out: list[tuple[Friendship, str, User]] = []
        for row in rows:
            if row.addressee_user_id == user_id:
                req_dir = "incoming"
                other = row.requester
            else:
                req_dir = "outgoing"
                other = row.addressee
            if other is None or not other.is_active:
                continue
            out.append((row, req_dir, other))
        return out

    async def mutual_counts(
        self,
        *,
        caller_id: int,
        target_ids: list[int],
    ) -> dict[int, int]:
        if not target_ids:
            return {}
        caller_friends = await self.list_accepted_friend_ids(caller_id)
        if not caller_friends:
            return {tid: 0 for tid in target_ids}
        rows = (
            await self.session.execute(
                select(Friendship.user_low_id, Friendship.user_high_id).where(
                    Friendship.status == "accepted",
                    or_(
                        Friendship.user_low_id.in_(target_ids),
                        Friendship.user_high_id.in_(target_ids),
                    ),
                )
            )
        ).all()
        target_set = set(target_ids)
        friends_of_target: dict[int, set[int]] = defaultdict(set)
        for low, high in rows:
            if low in target_set:
                friends_of_target[low].add(high)
            if high in target_set:
                friends_of_target[high].add(low)
        return {
            tid: len((friends_of_target[tid] & caller_friends) - {caller_id, tid})
            for tid in target_ids
        }

    async def shared_trips_counts(
        self,
        *,
        caller_id: int,
        target_ids: list[int],
    ) -> dict[int, int]:
        if not target_ids:
            return {}
        caller_trip_ids = list(
            (
                await self.session.scalars(
                    select(TripMember.trip_id).where(
                        TripMember.user_id == caller_id,
                        TripMember.status == "active",
                    )
                )
            ).all()
        )
        if not caller_trip_ids:
            return {tid: 0 for tid in target_ids}
        rows = (
            await self.session.execute(
                select(TripMember.user_id, func.count(TripMember.trip_id))
                .where(
                    TripMember.trip_id.in_(caller_trip_ids),
                    TripMember.user_id.in_(target_ids),
                    TripMember.status == "active",
                )
                .group_by(TripMember.user_id)
            )
        ).all()
        counts = {int(uid): int(cnt) for uid, cnt in rows}
        return {tid: counts.get(tid, 0) for tid in target_ids}

    async def delete_pair(self, friendship: Friendship) -> None:
        await self.session.execute(
            delete(Friendship).where(Friendship.friendship_id == friendship.friendship_id)
        )
