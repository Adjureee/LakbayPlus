"""Per-user and guest AI request quota helpers."""

import uuid

from app.core.config import Settings
from app.core.exceptions import LakbayAPIError
from app.core.provider_usage import ProviderLimiter
from app.features.users.models import User
from app.integrations.groq.errors import GroqRateLimitError

_ai_user_limiter = ProviderLimiter()
_GUEST_INSTALL_SEPARATOR = "|install="


def _reserve_user_ai_call(user_id: int, settings: Settings) -> None:
    """Charge one request to a signed-in traveler; call once per request, not per model."""
    _ai_user_limiter.reserve(
        f"groq:user:{user_id}",
        limit=settings.groq_user_requests_per_minute,
        code="ai_user_rate_limit_exceeded",
        message="Too many AI requests. Please try again shortly.",
    )
    _ai_user_limiter.reserve(
        f"groq:user:{user_id}:day",
        limit=settings.groq_user_requests_per_day,
        window_seconds=86400,
        code="ai_user_daily_limit_exceeded",
        message="You have reached today's AI limit. Please try again tomorrow.",
    )


def guest_key_for(address: str, install_id: str | None) -> str:
    """The key a guest's allowance is counted under: the client address, plus the
    app install when the app sent a valid install id (a UUID it made up on first run).

    Phones on mobile data often share one carrier address; the install keeps their
    allowances apart.
    """
    if install_id:
        try:
            install = str(uuid.UUID(install_id.strip()))
        except ValueError:
            install = ""
        if install:
            return f"{address}{_GUEST_INSTALL_SEPARATOR}{install}"
    return address


def _reserve_guest_ai_call(guest_key: str, settings: Settings) -> None:
    """Charge one request to a guest; call once per request, not per model."""
    address, separator, _ = guest_key.partition(_GUEST_INSTALL_SEPARATOR)
    if separator:
        # Install ids are the client's own, so a new one every request would get a
        # fresh allowance; the address still has a daily ceiling.
        _ai_user_limiter.reserve(
            f"groq:guest-ip:{address}:day",
            limit=settings.guest_ai_requests_per_ip_per_day,
            window_seconds=86400,
            code="ai_guest_daily_limit_exceeded",
            message=(
                "You have reached today's guest AI limit. Sign in to keep chatting."
            ),
        )
    _ai_user_limiter.reserve(
        f"groq:guest:{guest_key}",
        limit=settings.guest_ai_requests_per_minute,
        code="ai_guest_rate_limit_exceeded",
        message="Too many AI requests. Please try again shortly.",
    )
    _ai_user_limiter.reserve(
        f"groq:guest:{guest_key}:day",
        limit=settings.guest_ai_requests_per_day,
        window_seconds=86400,
        code="ai_guest_daily_limit_exceeded",
        message=(
            "You have reached today's guest AI limit. Sign in to keep chatting."
        ),
    )
    _ai_user_limiter.reserve(
        "groq:guest:all:day",
        limit=settings.guest_ai_global_requests_per_day,
        window_seconds=86400,
        code="ai_guest_capacity_reached",
        message="Guest chat is full for today. Sign in to keep chatting.",
    )


def _reserve_ai_request(user: User | None, guest_key: str | None, settings: Settings) -> None:
    """Charge one traveler request, however many models it takes to answer.

    The traveler's per-minute and daily allowances count what they asked for, not
    how many models the server tried: each attempt is still held to the provider's
    own limits by the client.
    """
    if user is not None:
        _reserve_user_ai_call(user.user_id, settings)
    else:
        assert guest_key is not None
        _reserve_guest_ai_call(guest_key, settings)


def _groq_rate_limit_response(exc: GroqRateLimitError) -> LakbayAPIError:
    return LakbayAPIError(
        exc.message,
        code="groq_rate_limit_exceeded",
        status_code=429,
        details={"retry_after_seconds": exc.retry_after_seconds},
        headers={"Retry-After": str(exc.retry_after_seconds)},
    )
