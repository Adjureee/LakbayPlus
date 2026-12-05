from typing import Annotated

from fastapi import APIRouter, Depends, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.dependencies import get_current_user
from app.db.session import get_db_session
from app.features.auth.schemas import (
    AdminRegisterRequest,
    AuthResponse,
    GoogleAuthRequest,
    LoginRequest,
    LogoutRequest,
    MessageResponse,
    PasswordResetConfirm,
    PasswordResetRequest,
    RefreshRequest,
    RegisterRequest,
)
from app.features.auth.service import AuthService
from app.features.users.models import User
from app.integrations.email.client import EmailClient, get_email_client


router = APIRouter(prefix="/auth", tags=["auth"])


@router.post(
    "/register",
    response_model=AuthResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Register a traveler account",
)
async def register(
    data: RegisterRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> AuthResponse:
    return await AuthService(session).register_user(data)


@router.post(
    "/register/admin",
    response_model=AuthResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Register an admin account",
)
async def register_admin(
    data: AdminRegisterRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> AuthResponse:
    return await AuthService(session).register_admin(data)


@router.post(
    "/login",
    response_model=AuthResponse,
    summary="Log in with email and password",
)
async def login(
    data: LoginRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> AuthResponse:
    return await AuthService(session).login(data)


@router.post(
    "/google",
    response_model=AuthResponse,
    summary="Sign in or register using a Google ID token",
)
async def google_login(
    data: GoogleAuthRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> AuthResponse:
    return await AuthService(session).google_login(data)


@router.post(
    "/refresh",
    response_model=AuthResponse,
    summary="Rotate refresh token and issue a new access token",
)
async def refresh(
    data: RefreshRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> AuthResponse:
    return await AuthService(session).refresh(data)


@router.post(
    "/logout",
    response_model=MessageResponse,
    summary="Log out by revoking a refresh token",
)
async def logout(
    data: LogoutRequest,
    current_user: Annotated[User, Depends(get_current_user)],
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> MessageResponse:
    await AuthService(session).logout(
        refresh_token=data.refresh_token,
        user=current_user,
    )

    return MessageResponse(message="Logged out successfully.")


@router.post(
    "/password-reset/request",
    response_model=MessageResponse,
    summary="Email a 6-digit password reset code",
)
async def request_password_reset(
    data: PasswordResetRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    email_client: Annotated[EmailClient, Depends(get_email_client)],
) -> MessageResponse:
    await AuthService(session).request_password_reset(data, email_client=email_client)

    return MessageResponse(
        message="If an account uses that email, we sent a 6-digit code. It works for 15 minutes.",
    )


@router.post(
    "/password-reset/confirm",
    response_model=MessageResponse,
    summary="Set a new password with the emailed code",
)
async def confirm_password_reset(
    data: PasswordResetConfirm,
    session: Annotated[AsyncSession, Depends(get_db_session)],
) -> MessageResponse:
    await AuthService(session).confirm_password_reset(data)

    return MessageResponse(message="Your password was changed. Sign in with the new one.")
