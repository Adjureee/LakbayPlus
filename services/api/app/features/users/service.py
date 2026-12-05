from fastapi import UploadFile, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings, get_settings
from app.core.exceptions import LakbayAPIError
from app.core.provider_usage import ProviderLimiter
from app.features.users.models import User
from app.features.users.repository import UserRepository
from app.features.users.schemas import (
    AdminUserDirectoryResponse,
    AdminUserItem,
    AdminUserStatusUpdate,
    UserResponse,
    UserSearchItem,
    UserUpdateRequest,
)
from app.integrations.storage.client import CloudinaryStorageClient
from app.integrations.storage.uploads import (
    read_validated_image,
    reserve_cloudinary_upload,
)


_user_search_limiter = ProviderLimiter()


class UserService:
    def __init__(
        self,
        session: AsyncSession,
        *,
        storage_client: CloudinaryStorageClient | None = None,
        settings: Settings | None = None,
    ) -> None:
        self.session = session
        self.users = UserRepository(session)
        self.storage_client = storage_client
        self.settings = settings or get_settings()

    async def admin_directory(
        self, *, search: str | None, limit: int, offset: int
    ) -> AdminUserDirectoryResponse:
        total, signed_in, matching, users, active_ids = await self.users.admin_directory(
            search=search, limit=limit, offset=offset
        )
        return AdminUserDirectoryResponse(
            total_users=total,
            signed_in_users=signed_in,
            matching_users=matching,
            items=[
                AdminUserItem(
                    user_id=user.user_id,
                    full_name=user.full_name,
                    email=user.email,
                    role=user.role,
                    is_active=user.is_active,
                    has_active_session=user.is_active and user.user_id in active_ids,
                )
                for user in users
            ],
        )

    async def set_user_active(
        self,
        *,
        admin: User,
        target_user_id: int,
        data: AdminUserStatusUpdate,
    ) -> AdminUserItem:
        if admin.user_id == target_user_id and not data.is_active:
            raise LakbayAPIError(
                "You cannot deactivate your own administrator account.",
                code="cannot_deactivate_self",
                status_code=status.HTTP_400_BAD_REQUEST,
            )
        target = await self.users.get_by_id(target_user_id)
        if target is None:
            raise LakbayAPIError(
                "User account was not found.",
                code="user_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        updated, has_session = await self.users.set_active_status(
            user=target, is_active=data.is_active
        )
        await self.session.commit()
        await self.session.refresh(updated)
        return AdminUserItem(
            user_id=updated.user_id,
            full_name=updated.full_name,
            email=updated.email,
            role=updated.role,
            is_active=updated.is_active,
            has_active_session=has_session,
        )

    async def delete_user(self, *, admin: User, target_user_id: int) -> None:
        if admin.user_id == target_user_id:
            raise LakbayAPIError(
                "You cannot delete your own administrator account.",
                code="cannot_delete_self",
                status_code=status.HTTP_400_BAD_REQUEST,
            )
        target = await self.users.get_by_id(target_user_id)
        if target is None:
            raise LakbayAPIError(
                "User account was not found.",
                code="user_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )
        await self.users.delete_account(user=target)
        await self.session.commit()

    async def delete_me(self, *, user: User) -> None:
        """Soft-delete the current traveler's own account."""
        if user.role == "admin":
            raise LakbayAPIError(
                "You cannot delete your own administrator account.",
                code="cannot_delete_self",
                status_code=status.HTTP_400_BAD_REQUEST,
            )
        await self.users.soft_delete_account(user=user)
        await self.session.commit()

    async def search(self, *, user: User, query: str) -> list[UserSearchItem]:
        """Travelers to invite, found by username or name (never by email)."""
        cleaned = query.strip().removeprefix("@").strip()
        if len(cleaned) < 2:
            return []
        _user_search_limiter.reserve(
            f"user-search:{user.user_id}",
            limit=30,
            code="user_search_rate_limited",
            message="Too many searches. Please try again shortly.",
        )
        found = await self.users.search_by_username_or_name(
            query=cleaned, exclude_user_id=user.user_id, limit=8,
        )
        return [
            UserSearchItem(
                user_id=item.user_id,
                username=item.username,
                full_name=item.full_name,
                avatar_url=item.avatar_url,
            )
            for item in found
        ]

    async def get_me(self, user: User) -> UserResponse:
        return UserResponse.model_validate(user)

    async def update_me(
        self,
        *,
        user: User,
        data: UserUpdateRequest,
    ) -> UserResponse:
        update_data = data.model_dump(exclude_unset=True)

        if not update_data:
            raise LakbayAPIError(
                "At least one profile field must be provided.",
                code="empty_profile_update",
                status_code=status.HTTP_400_BAD_REQUEST,
            )

        new_username = update_data.get("username")
        if new_username is not None and new_username != (user.username or "").lower():
            if await self.users.username_taken(new_username, except_user_id=user.user_id):
                raise LakbayAPIError(
                    "That username is already taken.",
                    code="username_taken",
                    status_code=status.HTTP_409_CONFLICT,
                )

        updated_user = await self.users.update_profile(
            user=user,
            full_name=update_data.get("full_name"),
            avatar_url=update_data.get("avatar_url"),
            username=new_username,
            headline=update_data.get("headline"),
            location=update_data.get("location"),
        )
        await self.session.commit()
        await self.session.refresh(updated_user)

        return UserResponse.model_validate(updated_user)

    async def upload_cover(self, *, user: User, file: UploadFile) -> UserResponse:
        file_bytes = await read_validated_image(file, self.settings)
        reserve_cloudinary_upload(user_id=user.user_id, settings=self.settings)

        storage = self.storage_client or CloudinaryStorageClient(self.settings)
        result = await storage.upload_image(
            file_bytes=file_bytes,
            filename=file.filename,
            content_type=(file.content_type or "").lower(),
            folder_suffix=f"users/{user.user_id}/cover",
        )

        updated_user = await self.users.set_cover_url(user=user, cover_url=result.image_url)
        await self.session.commit()
        await self.session.refresh(updated_user)
        return UserResponse.model_validate(updated_user)

    async def remove_cover(self, *, user: User) -> UserResponse:
        """Back to the app's default banner."""
        updated_user = await self.users.set_cover_url(user=user, cover_url=None)
        await self.session.commit()
        await self.session.refresh(updated_user)
        return UserResponse.model_validate(updated_user)

    async def upload_avatar(self, *, user: User, file: UploadFile) -> UserResponse:
        file_bytes = await read_validated_image(file, self.settings)
        reserve_cloudinary_upload(user_id=user.user_id, settings=self.settings)

        storage = self.storage_client or CloudinaryStorageClient(self.settings)
        result = await storage.upload_image(
            file_bytes=file_bytes,
            filename=file.filename,
            content_type=(file.content_type or "").lower(),
            folder_suffix=f"users/{user.user_id}/profile",
        )

        updated_user = await self.users.update_profile(user=user, avatar_url=result.image_url)
        await self.session.commit()
        await self.session.refresh(updated_user)
        return UserResponse.model_validate(updated_user)
