import ipaddress
import logging
from typing import Annotated

from fastapi import APIRouter, Depends, Request, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import get_settings
from app.core.dependencies import get_current_user, get_optional_current_user
from app.core.exceptions import LakbayAPIError
from app.db.session import get_db_session
from app.features.ai.background_jobs import (
    enqueue_chat_job,
    enqueue_itinerary_job,
    fetch_recent_ready_runs,
    fetch_run_status,
    run_chat_with_disconnect_push,
    run_itinerary_with_disconnect_push,
)
from app.features.ai.schemas import (
    AIChatRequest,
    AIChatResponse,
    AIItineraryGenerateRequest,
    AIItineraryGenerateResponse,
    AIItineraryRefineRequest,
    AIItineraryRefineResponse,
    AIRunStatusResponse,
    AITripDraftRequest,
    AITripDraftResponse,
)
from app.features.ai.refine_service import refine_itinerary_preview
from app.features.ai.service import AIItineraryService, guest_key_for
from app.features.planning.dependencies import get_planning_route_limiter
from app.features.routes.service import RouteService
from app.features.users.models import User
from app.integrations.groq.client import GroqClient, get_groq_client
from app.integrations.osrm.client import get_osrm_client

router = APIRouter(prefix="/ai", tags=["ai"])


def get_ai_chat_route_service(
    data: AIChatRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> RouteService | None:
    state = data.planning_state
    if state is None:
        return None
    needs_candidate_routes = bool(
        state.origin is not None
        and state.origin.lat is not None
        and state.origin.lng is not None
        and state.selected_transport_option_ids in (
            ["mode:personal_vehicle"], ["mode:walking"],
        )
    )
    if state.route_preferences is None and not needs_candidate_routes:
        return None
    get_planning_route_limiter().check(current_user.user_id)
    return RouteService(session, get_osrm_client())


def get_ai_itinerary_route_service(
    data: AIItineraryGenerateRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> RouteService | None:
    state = data.planning_state
    if state is None or state.route_preferences is None:
        return None
    get_planning_route_limiter().check(current_user.user_id)
    return RouteService(session, get_osrm_client())


@router.post(
    "/itineraries/generate",
    response_model=AIItineraryGenerateResponse,
    status_code=status.HTTP_200_OK,
    summary="Generate AI itinerary drafts",
    description=(
        "Protected endpoint that uses selected catalog destinations and optional "
        "rate rows to ask a configured Groq model for structured itinerary draft "
        "options. The response is validated before it is returned and no permanent "
        "trip is created in this phase."
    ),
)
async def generate_itinerary(
    data: AIItineraryGenerateRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
    groq_client: Annotated[GroqClient, Depends(get_groq_client)],
    route_service: Annotated[RouteService | None, Depends(get_ai_itinerary_route_service)],
) -> AIItineraryGenerateResponse:
    return await run_itinerary_with_disconnect_push(
        session=session,
        user=current_user,
        data=data,
        groq_client=groq_client,
        route_service=route_service,
    )


@router.post(
    "/itineraries/refine",
    response_model=AIItineraryRefineResponse,
    status_code=status.HTTP_200_OK,
    summary="Preview a scoped AI itinerary refinement",
    description=(
        "Protected endpoint that refines a single day, swaps a stop, adjusts "
        "pace/budget, or applies a traveler instruction while preserving pinned "
        "stops and returning a non-mutating before/after preview."
    ),
)
async def refine_itinerary(
    data: AIItineraryRefineRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
    groq_client: Annotated[GroqClient, Depends(get_groq_client)],
) -> AIItineraryRefineResponse:
    return await refine_itinerary_preview(
        session=session,
        groq_client=groq_client,
        user=current_user,
        data=data,
    )


@router.post(
    "/itineraries/generate/guest",
    response_model=AIItineraryGenerateResponse,
    status_code=status.HTTP_200_OK,
    summary="Generate AI itinerary drafts without signing in",
    description=(
        "Public, rate-limited version of /ai/itineraries/generate for onboarding "
        "and signed-out travelers. Uses the same per-client and shared daily guest "
        "quotas as /ai/chat/guest and enforces default model selection."
    ),
)
async def generate_guest_itinerary(
    data: AIItineraryGenerateRequest,
    request: Request,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    groq_client: Annotated[GroqClient, Depends(get_groq_client)],
) -> AIItineraryGenerateResponse:
    if not get_settings().guest_ai_chat_enabled:
        raise LakbayAPIError(
            "Sign in to generate Lakbay AI itineraries.",
            code="guest_ai_chat_disabled",
            status_code=status.HTTP_403_FORBIDDEN,
        )
    # Guests may not pick a costlier model role, run comparison mode, or bypass fallbacks.
    data = data.model_copy(
        update={
            "model_role": "default",
            "allow_fallback": True,
            "compare_models": False,
        }
    )
    return await AIItineraryService(session, groq_client, None).generate_itinerary(
        user=None,
        data=data,
        guest_key=guest_client_key(request),
    )


@router.post(
    "/chat",
    response_model=AIChatResponse,
    status_code=status.HTTP_200_OK,
    summary="Chat with Lakbay AI",
    description=(
        "Protected free-text assistant endpoint. It sends the user's message, "
        "optional conversation history, and optional context to the configured "
        "Groq model and returns a natural-language assistant response. When "
        "planning_state is supplied, it also returns validated state updates and "
        "a recalculated stateless planning preview."
    ),
)
async def chat(
    data: AIChatRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
    groq_client: Annotated[GroqClient, Depends(get_groq_client)],
    route_service: Annotated[RouteService | None, Depends(get_ai_chat_route_service)],
) -> AIChatResponse:
    return await run_chat_with_disconnect_push(
        session=session,
        user=current_user,
        data=data,
        groq_client=groq_client,
        route_service=route_service,
    )


@router.post(
    "/jobs/itineraries",
    response_model=AIRunStatusResponse,
    status_code=status.HTTP_202_ACCEPTED,
    summary="Start AI itinerary generation in the background and push when ready",
)
async def start_itinerary_job(
    data: AIItineraryGenerateRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
    groq_client: Annotated[GroqClient, Depends(get_groq_client)],
    route_service: Annotated[RouteService | None, Depends(get_ai_itinerary_route_service)],
) -> AIRunStatusResponse:
    return await enqueue_itinerary_job(
        session=session,
        user=current_user,
        data=data,
        groq_client=groq_client,
        route_service=route_service,
    )


@router.post(
    "/jobs/chat",
    response_model=AIRunStatusResponse,
    status_code=status.HTTP_202_ACCEPTED,
    summary="Start AI chat generation in the background and push when ready",
)
async def start_chat_job(
    data: AIChatRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
    groq_client: Annotated[GroqClient, Depends(get_groq_client)],
    route_service: Annotated[RouteService | None, Depends(get_ai_chat_route_service)],
) -> AIRunStatusResponse:
    return await enqueue_chat_job(
        session=session,
        user=current_user,
        data=data,
        groq_client=groq_client,
        route_service=route_service,
    )


@router.get(
    "/runs/recent-ready",
    response_model=list[AIRunStatusResponse],
    summary="Fetch recently completed AI generation runs with saved payloads",
)
async def get_recent_ready_runs(
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> list[AIRunStatusResponse]:
    return await fetch_recent_ready_runs(session=session, user=current_user)


@router.get(
    "/runs/{run_id}",
    response_model=AIRunStatusResponse,
    summary="Fetch status and saved payload of one owned AI generation run",
)
async def get_run_status(
    run_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> AIRunStatusResponse:
    return await fetch_run_status(session=session, user=current_user, run_id=run_id)


_address_shape_log = logging.getLogger("app.ai.guest_address")
# Where a proxy hop, not a phone, would come from: private, carrier-grade NAT
# (often used inside hosting platforms), loopback and link-local ranges.
_INTERNAL_NETWORKS = tuple(
    ipaddress.ip_network(n)
    for n in (
        "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10",
        "127.0.0.0/8", "169.254.0.0/16", "::1/128", "fc00::/7", "fe80::/10",
    )
)


def _address_shape(request: Request) -> str:
    """How the proxies in front of the API describe the caller, without any address.

    TEMPORARY (added 2026-12-10): to learn which X-Forwarded-For entry Render
    itself writes, so the guest key can trust that one instead of the first entry,
    which a caller may set. Remove once decided.
    """
    entries = [e.strip() for e in request.headers.get("x-forwarded-for", "").split(",") if e.strip()]

    def kind(value: str) -> str:
        try:
            ip = ipaddress.ip_address(value)
        except ValueError:
            return "bad"
        return "internal" if any(ip in net for net in _INTERNAL_NETWORKS) else "public"

    def position(header: str) -> str:
        value = request.headers.get(header, "").strip()
        if not value:
            return "absent"
        matches = [str(i) for i, entry in enumerate(entries) if entry == value]
        return f"xff[{','.join(matches)}]" if matches else "not_in_xff"

    peer = request.client.host if request.client else ""
    return (
        f"xff_entries={len(entries)} xff_kinds={','.join(kind(e) for e in entries) or '-'} "
        f"cf_connecting_ip={position('cf-connecting-ip')} "
        f"true_client_ip={position('true-client-ip')} "
        f"x_real_ip={position('x-real-ip')} "
        f"peer={kind(peer) if peer else 'absent'}"
    )


def guest_client_key(request: Request) -> str:
    """Identify a signed-out client for rate limiting.

    Behind Render's proxy the client address is the first X-Forwarded-For
    entry. It can be spoofed, so a shared daily cap also bounds guest usage.
    The app also sends its install id (X-Lakbay-Install), so phones that share
    one carrier address are counted apart.
    """
    _address_shape_log.info("guest_address_shape %s", _address_shape(request))
    forwarded = request.headers.get("x-forwarded-for", "")
    first = forwarded.split(",")[0].strip()
    if first:
        address = first[:64]
    else:
        address = request.client.host if request.client else "unknown"
    return guest_key_for(address, request.headers.get("x-lakbay-install"))


@router.post(
    "/chat/guest",
    response_model=AIChatResponse,
    status_code=status.HTTP_200_OK,
    summary="Chat with Lakbay AI without signing in",
    description=(
        "Public, rate-limited version of /ai/chat for signed-out travelers, so "
        "the mobile app never ships an AI provider key. Limits are per client "
        "address with a shared daily cap. Road routes for suggestion cards are "
        "not calculated for guests."
    ),
)
async def guest_chat(
    data: AIChatRequest,
    request: Request,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    groq_client: Annotated[GroqClient, Depends(get_groq_client)],
) -> AIChatResponse:
    if not get_settings().guest_ai_chat_enabled:
        raise LakbayAPIError(
            "Sign in to chat with Lakbay AI.",
            code="guest_ai_chat_disabled",
            status_code=status.HTTP_403_FORBIDDEN,
        )
    # Guests may not pick a costlier model role or skip the fallback chain.
    data = data.model_copy(update={"model_role": "default", "allow_fallback": True})
    return await AIItineraryService(session, groq_client, None).chat(
        user=None,
        data=data,
        guest_key=guest_client_key(request),
    )


@router.post(
    "/trip-draft",
    response_model=AITripDraftResponse,
    status_code=status.HTTP_200_OK,
    summary="Draft a trip from a free-text request",
    description=(
        "Quick structured trip draft for onboarding and prompt-to-trip flows. "
        "Works signed in (user AI limits) or as a guest (per-client guest limits). "
        "Drafts are suggestions; /ai/itineraries/generate builds validated ones."
    ),
)
async def trip_draft(
    data: AITripDraftRequest,
    request: Request,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User | None, Depends(get_optional_current_user)],
    groq_client: Annotated[GroqClient, Depends(get_groq_client)],
) -> AITripDraftResponse:
    if current_user is None and not get_settings().guest_ai_chat_enabled:
        raise LakbayAPIError(
            "Sign in to use Lakbay AI.",
            code="guest_ai_chat_disabled",
            status_code=status.HTTP_403_FORBIDDEN,
        )
    return await AIItineraryService(session, groq_client, None).trip_draft(
        user=current_user,
        data=data,
        guest_key=None if current_user is not None else guest_client_key(request),
    )
