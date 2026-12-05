from datetime import UTC, datetime

from sqlalchemy import delete, distinct, func, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.features.auth.models import RefreshToken
from app.features.expenses.models import TripExpense, TripExpenseSplit
from app.features.memories.models import TripMemory
from app.features.reviews.models import TripReview
from app.features.trips.models import Trip, TripMember, TripTask
from app.features.users.models import User
from app.features.users.usernames import username_seed, with_suffix


class UserRepository:
    def __init__(self, session: AsyncSession) -> None:
        self.session = session

    async def get_by_id(self, user_id: int) -> User | None:
        result = await self.session.execute(
            select(User).where(User.user_id == user_id),
        )

        return result.scalar_one_or_none()

    async def get_by_email(self, email: str) -> User | None:
        result = await self.session.execute(
            select(User).where(User.email == email),
        )

        return result.scalar_one_or_none()

    async def get_by_username(self, username: str) -> User | None:
        result = await self.session.execute(
            select(User).where(func.lower(User.username) == username.lower()),
        )

        return result.scalar_one_or_none()

    async def username_taken(self, username: str, *, except_user_id: int | None = None) -> bool:
        statement = select(User.user_id).where(func.lower(User.username) == username.lower())
        if except_user_id is not None:
            statement = statement.where(User.user_id != except_user_id)
        return (await self.session.execute(statement.limit(1))).first() is not None

    async def unique_username(self, full_name: str, email: str) -> str:
        seed = username_seed(full_name, email)
        attempt = 1
        while await self.username_taken(candidate := with_suffix(seed, attempt)):
            attempt += 1
        return candidate

    async def search_by_username_or_name(
        self, *, query: str, exclude_user_id: int, limit: int
    ) -> list[User]:
        """Active users whose username or name starts with the query."""
        pattern = f"{query.lower()}%"
        result = await self.session.execute(
            select(User)
            .where(
                User.is_active.is_(True),
                User.user_id != exclude_user_id,
                User.username.is_not(None),
                or_(func.lower(User.username).like(pattern), func.lower(User.full_name).like(pattern)),
            )
            .order_by(func.lower(User.username))
            .limit(limit)
        )
        return list(result.scalars().all())

    async def admin_directory(
        self, *, search: str | None, limit: int, offset: int
    ) -> tuple[int, int, int, list[User], set[int]]:
        now = datetime.now(UTC)
        total_users = await self.session.scalar(select(func.count(User.user_id))) or 0
        signed_in_users = await self.session.scalar(
            select(func.count(distinct(RefreshToken.user_id)))
            .join(User, User.user_id == RefreshToken.user_id)
            .where(
                User.is_active.is_(True),
                RefreshToken.revoked_at.is_(None),
                RefreshToken.expires_at > now,
            )
        ) or 0

        condition = None
        if search:
            pattern = f"%{search.strip()}%"
            condition = or_(User.full_name.ilike(pattern), User.email.ilike(pattern))
        count_query = select(func.count(User.user_id))
        users_query = select(User)
        if condition is not None:
            count_query = count_query.where(condition)
            users_query = users_query.where(condition)
        matching_users = await self.session.scalar(count_query) or 0
        users = list(
            (await self.session.scalars(
                users_query.order_by(func.lower(User.full_name), User.user_id)
                .limit(limit)
                .offset(offset)
            )).all()
        )
        if not users:
            return total_users, signed_in_users, matching_users, users, set()
        active_ids = set(
            (await self.session.scalars(
                select(RefreshToken.user_id)
                .where(
                    RefreshToken.user_id.in_([user.user_id for user in users]),
                    RefreshToken.revoked_at.is_(None),
                    RefreshToken.expires_at > now,
                )
                .distinct()
            )).all()
        )
        return total_users, signed_in_users, matching_users, users, active_ids

    async def create(
        self,
        *,
        full_name: str,
        email: str,
        password_hash: str,
        role: str,
        avatar_url: str | None = None,
    ) -> User:
        user = User(
            full_name=full_name,
            email=email,
            password_hash=password_hash,
            role=role,
            avatar_url=avatar_url,
            username=await self.unique_username(full_name, email),
        )
        self.session.add(user)
        await self.session.flush()

        return user

    async def update_profile(
        self,
        *,
        user: User,
        full_name: str | None = None,
        avatar_url: str | None = None,
        username: str | None = None,
        headline: str | None = None,
        location: str | None = None,
    ) -> User:
        if full_name is not None:
            user.full_name = full_name

        if username is not None:
            user.username = username

        if avatar_url is not None:
            user.avatar_url = avatar_url

        if headline is not None:
            user.headline = headline.strip() or None

        if location is not None:
            user.location = location.strip() or None

        await self.session.flush()

        return user

    async def set_cover_url(self, *, user: User, cover_url: str | None) -> User:
        """Sets the profile banner photo, or clears it with None."""
        user.cover_url = cover_url
        await self.session.flush()
        return user

    async def set_active_status(self, *, user: User, is_active: bool) -> tuple[User, bool]:
        """Update account activation state and revoke active tokens on deactivation."""
        now = datetime.now(UTC)
        user.is_active = is_active
        if not is_active:
            await self.session.execute(
                update(RefreshToken)
                .where(
                    RefreshToken.user_id == user.user_id,
                    RefreshToken.revoked_at.is_(None),
                )
                .values(revoked_at=now)
            )
        await self.session.flush()
        has_active_session = False
        if is_active:
            token_count = await self.session.scalar(
                select(func.count(RefreshToken.token_id)).where(
                    RefreshToken.user_id == user.user_id,
                    RefreshToken.revoked_at.is_(None),
                    RefreshToken.expires_at > now,
                )
            )
            has_active_session = (token_count or 0) > 0
        return user, has_active_session

    async def soft_delete_account(self, *, user: User) -> None:
        """Deactivate a user account, clear PII, and revoke active refresh tokens."""
        now = datetime.now(UTC)
        user.is_active = False
        user.email = f"deleted+{user.user_id}@deleted.lakbay.app"
        user.username = None
        user.full_name = "Deleted User"
        user.avatar_url = None
        user.cover_url = None
        user.headline = None
        user.location = None
        user.contact_number = None
        await self.session.execute(
            update(RefreshToken)
            .where(
                RefreshToken.user_id == user.user_id,
                RefreshToken.revoked_at.is_(None),
            )
            .values(revoked_at=now)
        )
        await self.session.flush()

    async def delete_account(self, *, user: User) -> None:
        """Delete a user account after clearing RESTRICT child references."""
        user_id = user.user_id
        member_ids = list(
            (
                await self.session.scalars(
                    select(TripMember.trip_member_id).where(TripMember.user_id == user_id)
                )
            ).all()
        )
        expense_condition = TripExpense.created_by_user_id == user_id
        if member_ids:
            expense_condition = or_(
                expense_condition,
                TripExpense.paid_by_trip_member_id.in_(member_ids),
            )
        expense_ids = list(
            (
                await self.session.scalars(
                    select(TripExpense.trip_expense_id).where(expense_condition)
                )
            ).all()
        )
        if member_ids or expense_ids:
            split_conditions = []
            if member_ids:
                split_conditions.append(TripExpenseSplit.trip_member_id.in_(member_ids))
            if expense_ids:
                split_conditions.append(TripExpenseSplit.trip_expense_id.in_(expense_ids))
            await self.session.execute(
                delete(TripExpenseSplit).where(or_(*split_conditions))
            )
        if expense_ids:
            await self.session.execute(
                delete(TripExpense).where(TripExpense.trip_expense_id.in_(expense_ids))
            )

        memory_condition = TripMemory.uploaded_by_user_id == user_id
        if member_ids:
            memory_condition = or_(
                memory_condition,
                TripMemory.uploaded_by_trip_member_id.in_(member_ids),
            )
        await self.session.execute(delete(TripMemory).where(memory_condition))

        review_condition = TripReview.user_id == user_id
        if member_ids:
            review_condition = or_(
                review_condition,
                TripReview.trip_member_id.in_(member_ids),
            )
        await self.session.execute(delete(TripReview).where(review_condition))

        from app.features.friends.models import Friendship

        await self.session.execute(
            delete(Friendship).where(
                or_(
                    Friendship.user_low_id == user_id,
                    Friendship.user_high_id == user_id,
                )
            )
        )
        await self.session.execute(
            delete(TripTask).where(TripTask.created_by_user_id == user_id)
        )
        await self.session.execute(delete(Trip).where(Trip.owner_user_id == user_id))
        await self.session.delete(user)
        await self.session.flush()

