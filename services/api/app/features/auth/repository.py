from datetime import UTC, datetime

from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.features.auth.models import PasswordResetCode, RefreshToken


class RefreshTokenRepository:
    def __init__(self, session: AsyncSession) -> None:
        self.session = session

    async def create(
        self,
        *,
        user_id: int,
        token_hash: str,
        expires_at: datetime,
    ) -> RefreshToken:
        refresh_token = RefreshToken(
            user_id=user_id,
            token_hash=token_hash,
            expires_at=expires_at,
        )
        self.session.add(refresh_token)
        await self.session.flush()

        return refresh_token

    async def get_active_by_hash(self, token_hash: str) -> RefreshToken | None:
        now = datetime.now(UTC)
        statement = select(RefreshToken).where(
            RefreshToken.token_hash == token_hash,
            RefreshToken.revoked_at.is_(None),
            RefreshToken.expires_at > now,
        )
        result = await self.session.execute(statement)

        return result.scalar_one_or_none()

    async def revoke(self, refresh_token: RefreshToken) -> None:
        refresh_token.revoked_at = datetime.now(UTC)
        await self.session.flush()

    async def revoke_all_for_user(self, user_id: int) -> None:
        await self.session.execute(
            update(RefreshToken)
            .where(RefreshToken.user_id == user_id, RefreshToken.revoked_at.is_(None))
            .values(revoked_at=datetime.now(UTC)),
        )
        await self.session.flush()


class PasswordResetCodeRepository:
    def __init__(self, session: AsyncSession) -> None:
        self.session = session

    async def create(
        self,
        *,
        user_id: int,
        code_hash: str,
        expires_at: datetime,
    ) -> PasswordResetCode:
        code = PasswordResetCode(
            user_id=user_id,
            code_hash=code_hash,
            expires_at=expires_at,
            created_at=datetime.now(UTC),
        )
        self.session.add(code)
        await self.session.flush()
        return code

    async def get_active(self, user_id: int) -> PasswordResetCode | None:
        statement = (
            select(PasswordResetCode)
            .where(
                PasswordResetCode.user_id == user_id,
                PasswordResetCode.used_at.is_(None),
                PasswordResetCode.expires_at > datetime.now(UTC),
            )
            .order_by(PasswordResetCode.created_at.desc())
            .limit(1)
        )
        return (await self.session.execute(statement)).scalar_one_or_none()

    async def count_created_since(self, user_id: int, since: datetime) -> int:
        statement = select(func.count()).where(
            PasswordResetCode.user_id == user_id,
            PasswordResetCode.created_at > since,
        )
        return int((await self.session.execute(statement)).scalar_one())

    async def invalidate_active(self, user_id: int) -> None:
        await self.session.execute(
            update(PasswordResetCode)
            .where(
                PasswordResetCode.user_id == user_id,
                PasswordResetCode.used_at.is_(None),
            )
            .values(used_at=datetime.now(UTC)),
        )
        await self.session.flush()

    async def mark_used(self, code: PasswordResetCode) -> None:
        code.used_at = datetime.now(UTC)
        await self.session.flush()

    async def count_attempt(self, code: PasswordResetCode) -> None:
        code.attempts = (code.attempts or 0) + 1
        await self.session.flush()
