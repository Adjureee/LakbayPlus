import json
import logging
import re
import uuid
from datetime import date, datetime
from decimal import Decimal
from time import monotonic, perf_counter
from typing import Any
from zoneinfo import ZoneInfo

from fastapi import status
from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings, get_settings
from app.core.exceptions import LakbayAPIError
from app.core.provider_usage import ProviderLimiter
from app.features.accommodations.models import Accommodation
from app.features.ai.models import AIGenerationRun
from app.features.ai.claims import CLAIM_NOTE, Finding, check_claims
from app.features.ai.short_answers import (
    describe,
    interpret_short_answer,
    is_vague_date_answer,
)
from app.features.ai.grounding import (
    FIGURE_NOTE,
    NO_DATA_ANSWER,
    align_text_with_cards,
    card_figures,
    card_figures_text,
    facts_by_destination,
    facts_text,
    filter_sentences,
    ground_figures,
    strip_missing_catalog_claims,
    _SENTENCE_END,
)
from app.features.ai.destination_resolver import (
    _distinctive,
    _tokens,
    match_destinations,
    pick_named_destinations,
    pick_single_destination,
)
from app.features.ai.geo_context import (
    compute_geographic_itinerary_plan,
    selected_geo_inputs,
)
from app.features.ai.repository import AIItineraryRepository
from app.features.ai.rag import VectorRAGRetriever
from app.features.ai.retrieval_intent import resolve_retrieval_intent
from app.features.ai.schemas import (
    AIChatRequest,
    AIChatResponse,
    AIItineraryOption,
    AIPlaceQuery,
    AIPlanningChatOutput,
    AIPlanningChatResult,
    AIPlanningStateUpdates,
    AIItineraryGenerateRequest,
    AIItineraryGenerateResponse,
    AIModelRunResult,
    AITripDraftRequest,
    AITripDraftResponse,
)
from app.features.ai.validators import (
    AIItineraryCatalog,
    AIOutputInvalidJsonError,
    AIOutputValidationError,
    _repair_truncated_json,
    parse_and_validate_itinerary_output,
)
from app.features.destinations.catalog_selection import (
    require_all_accommodations,
    require_all_destinations,
    require_all_transportations,
    require_rates_belong_to_destinations,
)
from app.features.destinations.service import DestinationService
from app.features.destinations.models import Destination
from app.features.destinations.region import (
    canonical_province_name,
    nearest_provinces,
    province_for_destination,
    region_status,
)
from app.features.ai.conversation_stage import compute_stage
from app.features.planning.schemas import PlanningOrigin, PlanningPreviewRequest, PlanningPreviewResponse, PlanningState
from app.features.planning.service import PlanningService
from app.features.recommendations.limits import MAX_SUGGESTIONS
from app.features.recommendations.schemas import (
    PlanningRecommendationItem,
    TopPlacesRequest,
)
from app.features.recommendations.service import (
    RecommendationService,
    planning_recommendation_from_top_place,
)
from app.features.routes.day_planner import (
    StopPlanInput,
    normalize_island_group,
    plan_multi_day_route,
)
from app.features.routes.multimodal import network_from_links
from app.features.routes.schemas import RouteCoordinate
from app.features.routes.sea_planner import PlannerPoint, haversine_km
from app.features.routes.service import RouteService
from app.features.sea_links.repository import SeaLinkRepository
from app.features.transportations.models import Transportation
from app.features.users.models import User
from app.integrations.groq.client import GroqClient
from app.integrations.groq.errors import GroqClientError, GroqRateLimitError
from app.integrations.groq.itinerary_schema import ITINERARY_RESPONSE_FORMAT
from app.integrations.groq.model_selector import (
    ModelSelection,
    select_comparison_models,
    select_fallback_llm_models,
    select_fallback_models,
    select_primary_model,
)
from app.integrations.groq.prompts import (
    CHAT_PROMPT_VERSION,
    ONBOARDING_CHAT_PROMPT_VERSION,
    PLANNING_PROMPT_VERSION,
    PROMPT_VERSION,
    build_chat_messages,
    build_geo_analytics_context,
    build_itinerary_messages,
    build_json_retry_nudge_messages,
    build_trip_draft_messages,
    TRIP_DRAFT_PROMPT_VERSION,
)

REQUEST_PURPOSE = "itinerary_generation"
GUEST_ITINERARY_REQUEST_PURPOSE = "guest_itinerary_generation"
CHAT_REQUEST_PURPOSE = "travel_chat"
GUEST_CHAT_REQUEST_PURPOSE = "guest_travel_chat"
TRIP_DRAFT_REQUEST_PURPOSE = "trip_draft"
GUEST_TRIP_DRAFT_REQUEST_PURPOSE = "guest_trip_draft"
# Destination names sent to ground a draft; enough for variety, few tokens.
TRIP_DRAFT_CATALOG_LIMIT = 150
_ai_user_limiter = ProviderLimiter()
_timing_log = logging.getLogger("app.ai.timing")
_CHAT_CACHE_MAXSIZE = 256
_CHAT_CACHE_TTL_SECONDS = 900.0
_stateless_chat_cache: dict[tuple[str, str, str], tuple[float, dict[str, Any]]] = {}
_FAST_GREETING_RE = re.compile(
    r"^\s*(?:hi+|hello+|hey+|good\s+(?:morning|afternoon|evening)|kumusta|musta|thanks|thank\s+you|ty|salamat)[!.,\s]*$",
    re.IGNORECASE,
)


def clear_chat_cache() -> None:
    """Clear cached stateless rag_chat replies."""
    _stateless_chat_cache.clear()


def _stateless_cache_key(data: AIChatRequest) -> tuple[str, str, str] | None:
    if (
        data.planning_state is not None
        or data.history
        or data.is_onboarding
        or data.context is not None
        or not data.use_rag
    ):
        return None
    normalized = re.sub(r"\s+", " ", data.message.strip().lower())
    if len(normalized) < 8:
        return None
    return (normalized, data.model_role, data.language)


def _get_cached_chat_payload(key: tuple[str, str, str]) -> dict[str, Any] | None:
    entry = _stateless_chat_cache.get(key)
    if entry is None:
        return None
    stored_at, payload = entry
    if monotonic() - stored_at > _CHAT_CACHE_TTL_SECONDS:
        _stateless_chat_cache.pop(key, None)
        return None
    return payload


def _store_cached_chat_payload(key: tuple[str, str, str], payload: dict[str, Any]) -> None:
    if key not in _stateless_chat_cache and len(_stateless_chat_cache) >= _CHAT_CACHE_MAXSIZE:
        _stateless_chat_cache.pop(next(iter(_stateless_chat_cache)))
    _stateless_chat_cache[key] = (monotonic(), payload)


def _log_timing(stage: str, started_at: float, **extra: object) -> None:
    """Log how long a stage of an AI request took; never logs user content."""
    details = " ".join(f"{key}={value}" for key, value in extra.items())
    _timing_log.info(
        "ai_timing stage=%s ms=%d %s", stage, _elapsed_ms(started_at), details
    )


def _log_claims(findings: list[Finding]) -> None:
    """Record which claims were flagged: category, rule and place only, never the text."""
    _timing_log.info(
        "ai_claims count=%d %s", len(findings),
        " ".join(f"{f.category}:{f.rule}:place={f.destination_id}" for f in findings),
    )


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


_GUEST_INSTALL_SEPARATOR = "|install="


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


class AIItineraryService:
    def __init__(
        self,
        session: AsyncSession,
        groq_client: GroqClient,
        route_service: RouteService | None = None,
    ) -> None:
        self.session = session
        self.ai = AIItineraryRepository(session)
        self.groq_client = groq_client
        self.route_service = route_service

    async def generate_itinerary(
        self,
        *,
        user: User | None,
        data: AIItineraryGenerateRequest,
        guest_key: str | None = None,
    ) -> AIItineraryGenerateResponse:
        if user is None and not guest_key:
            raise ValueError("Guest itinerary generation needs a guest_key.")
        settings = get_settings()
        planning_preview: PlanningPreviewResponse | None = None
        if data.planning_state is not None:
            planning_preview = await PlanningService(self.session, self.route_service).preview(
                PlanningPreviewRequest(input_revision=data.input_revision, state=data.planning_state)
            )
            _validate_generation_planning_state(data, planning_preview)
        destinations = await self.ai.list_active_destinations_by_ids(
            list(data.destination_ids),
        )
        require_all_destinations(data.destination_ids, destinations)

        accommodations = await self.ai.list_available_accommodations_by_ids(
            list(data.accommodation_ids),
        )
        require_all_accommodations(data.accommodation_ids, accommodations)

        transportations = await self.ai.list_available_transportations_by_ids(
            list(data.transportation_ids),
        )
        require_all_transportations(data.transportation_ids, transportations)
        require_rates_belong_to_destinations(
            accommodations=accommodations,
            transportations=transportations,
            destination_ids=set(data.destination_ids),
        )

        geo_analytics_context = None
        route_destination_order = None
        origin_pt: PlannerPoint | None = None
        travel_mode = "driving"
        if planning_preview is not None:
            route = planning_preview.route
            if route.travel_mode:
                travel_mode = route.travel_mode
            if (
                planning_preview.state.origin is not None
                and planning_preview.state.origin.lat is not None
                and planning_preview.state.origin.lng is not None
            ):
                origin_pt = PlannerPoint(
                    lat=float(planning_preview.state.origin.lat),
                    lng=float(planning_preview.state.origin.lng),
                    island_group=None,
                )
            if route.status == "calculated" and route.summary is not None:
                route_destination_order = tuple(
                    stop.destination_id
                    for stop in route.summary.stops
                    if not stop.is_origin and stop.destination_id is not None
                )
            recommendations, scored_groups = await selected_geo_inputs(
                session=self.session,
                user=user,
                preview=planning_preview,
                destinations=destinations,
                routes=self.route_service if user is not None else None,
                interests=data.interests,
            )
            geo_analytics_context = build_geo_analytics_context(
                planning_preview,
                recommendations=recommendations,
                scored_groups=scored_groups,
            )

        network = None
        if len(destinations) >= 2:
            network = network_from_links(await SeaLinkRepository(self.session).list_active_links())
        geo_plan = compute_geographic_itinerary_plan(
            destinations=destinations,
            day_count=data.day_count,
            origin=origin_pt,
            network=network,
            travel_mode=travel_mode,
        )
        if route_destination_order is None and len(destinations) >= 2:
            route_destination_order = geo_plan.ordered_destination_ids

        geographic_guidance = (
            {
                "suggested_day_clusters": geo_plan.suggested_day_clusters,
                "consecutive_legs": geo_plan.consecutive_legs,
            }
            if geo_plan.suggested_day_clusters
            else None
        )

        selections = self._select_models(settings=settings, data=data)
        catalog_payload = _build_catalog_payload(
            destinations=destinations,
            accommodations=accommodations,
            transportations=transportations,
        )
        validator_catalog = AIItineraryCatalog(
            destination_ids={destination.destination_id for destination in destinations},
            accommodation_ids={
                accommodation.accommodation_id for accommodation in accommodations
            },
            transportation_ids={
                transportation.transportation_id for transportation in transportations
            },
            total_budget=Decimal(data.total_budget),
            day_count=data.day_count,
            minimum_option_count=settings.ai_itinerary_option_count,
            required_destination_ids=set(data.destination_ids),
            route_destination_order=route_destination_order,
            destination_coords=geo_plan.destination_coords,
            destination_island_groups=geo_plan.destination_island_groups,
            required_accommodation_ids=set(data.accommodation_ids) if planning_preview else None,
            required_transportation_ids=set(data.transportation_ids) if planning_preview else None,
            accommodation_destination_ids={
                item.accommodation_id: item.destination_id for item in accommodations
            } if planning_preview else None,
            transportation_destination_ids={
                item.transportation_id: item.destination_id for item in transportations
            } if planning_preview else None,
        )
        messages = build_itinerary_messages(
            request=data,
            catalog=catalog_payload,
            option_count=settings.ai_itinerary_option_count,
            planning_preview=planning_preview,
            geo_analytics_context=geo_analytics_context,
            route_destination_order=route_destination_order,
            geographic_guidance=geographic_guidance,
        )
        quality_warnings = _itinerary_quality_warnings(
            destinations=destinations,
            transportations=transportations,
            traveler_count=data.traveler_count,
            planning_preview=planning_preview,
        )

        model_runs: list[AIModelRunResult] = []
        primary_options = []

        rate_limit_error: LakbayAPIError | None = None

        # One request for the traveler, however many models it takes.
        _reserve_ai_request(user, guest_key, settings)
        for selection in selections:
            try:
                run_result = await self._run_model_generation(
                    user=user,
                    guest_key=guest_key,
                    data=data,
                    selection=selection,
                    messages=messages,
                    catalog=validator_catalog,
                    option_count=settings.ai_itinerary_option_count,
                    planning_preview=planning_preview,
                    geo_analytics_context=geo_analytics_context,
                    quality_warnings=quality_warnings,
                    destinations=destinations,
                )
            except LakbayAPIError as exc:
                # On a rate limit, try the next (fallback) selection if there is one.
                if (
                    exc.code != "groq_rate_limit_exceeded"
                    or data.compare_models
                    or selection is selections[-1]
                ):
                    raise
                rate_limit_error = exc
                continue
            model_runs.append(run_result)

            if run_result.status == "succeeded" and not primary_options:
                primary_options = run_result.options

            if run_result.status == "succeeded" and not data.compare_models:
                break

        if not primary_options and rate_limit_error is not None and not model_runs:
            raise rate_limit_error

        if not primary_options:
            raise LakbayAPIError(
                "AI itinerary generation failed.",
                code="ai_generation_failed",
                status_code=status.HTTP_502_BAD_GATEWAY,
                details={
                    "model_runs": [
                        run.model_dump(exclude={"options"}) for run in model_runs
                    ],
                },
            )

        resp = AIItineraryGenerateResponse(
            options=primary_options,
            model_runs=model_runs,
            selected_generation_run_id=next(
                run.ai_generation_run_id for run in model_runs if run.status == "succeeded"
            ) if planning_preview else None,
            planning_preview=planning_preview,
            geo_analytics_context=geo_analytics_context,
        )
        if user is not None:
            succeeded_run_id = next(
                (run.ai_generation_run_id for run in model_runs if run.status == "succeeded"),
                None,
            )
            await self._persist_run_payload(
                run_id=succeeded_run_id,
                payload=resp.model_dump(mode="json"),
            )
        return resp

    async def _persist_run_payload(
        self,
        *,
        run_id: int | None,
        payload: dict[str, Any],
    ) -> None:
        if run_id is None:
            return
        row = await self.session.get(AIGenerationRun, run_id)
        if row is None:
            return
        row.result_payload = payload
        await self.session.commit()

    async def _respond_synthetic_chat(
        self,
        *,
        user: User | None,
        guest_key: str | None,
        data: AIChatRequest,
        chat_started: float,
        model_role: str,
        model_id: str,
        chat_response: str,
        mode: str = "chat",
        retrieved_context_raw: list[dict] | None = None,
        rag_matches: list[Any] | None = None,
        retrieval_coverage: dict[str, Any] | None = None,
        planning_content: str | None = None,
        catalog: list[tuple[int, str]] | None = None,
    ) -> AIChatResponse:
        run = await self.ai.create_generation_run(
            user_id=user.user_id if user is not None else None,
            request_purpose=(
                CHAT_REQUEST_PURPOSE if user is not None else GUEST_CHAT_REQUEST_PURPOSE
            ),
            model_role=model_role,
            model_id=model_id,
            prompt_version=(
                ONBOARDING_CHAT_PROMPT_VERSION
                if data.is_onboarding
                else CHAT_PROMPT_VERSION
            ),
            input_summary=_build_chat_input_summary(data),
            fallback_used=False,
        )
        await self.session.commit()
        await self.session.refresh(run)

        matches = rag_matches or []
        coverage = retrieval_coverage or {"status": "disabled", "destinations": [], "truncated": False}
        context_for_prompt = [m.to_prompt_dict() for m in matches]
        planning_result: AIPlanningChatResult | None = None
        validation_status = "not_run"
        final_response = chat_response
        if data.planning_state is not None and planning_content is not None:
            (
                final_response,
                planning_result,
                validation_status,
            ) = await _build_planning_chat_result(
                content=planning_content,
                data=data,
                session=self.session,
                route_service=self.route_service,
                retrieved_destination_ids={
                    match.source_id for match in matches if match.source == "destination"
                },
                named_destination_ids=[
                    match.source_id for match in matches if match.source == "destination"
                ],
                requested_locations=list(coverage.get("requested_locations") or []),
                retrieval_interest=coverage.get("interest"),
                catalog=catalog,
                support_text=_support_text(data, context_for_prompt),
                general_text=_general_text(data),
                support_by_place=facts_by_destination(context_for_prompt),
            )
            mode = "rag_chat" if context_for_prompt else "chat"

        response_context = (
            retrieved_context_raw
            if retrieved_context_raw is not None
            else [match.to_response_dict() for match in matches]
        )
        updated_run = await self.ai.update_generation_run(
            run,
            status="succeeded",
            validation_status=validation_status,
            response_time_ms=_elapsed_ms(chat_started),
            prompt_tokens=0,
            completion_tokens=0,
            total_tokens=0,
            output_summary={
                "response_length": len(final_response),
                "retrieved_context_count": len(response_context),
                "planning_update_status": (
                    planning_result.update_status if planning_result else None
                ),
                "planning_input_revision": (
                    planning_result.input_revision if planning_result else None
                ),
                "fast_path": True,
            },
        )
        await self.session.commit()
        await self.session.refresh(updated_run)
        _log_timing("chat_total", chat_started, fast_path=True)
        resp = AIChatResponse(
            chat_response=final_response,
            mode=mode,
            model_role=updated_run.model_role,
            model_id=updated_run.model_id,
            ai_generation_run_id=updated_run.ai_generation_run_id,
            retrieved_context=response_context,
            planning=planning_result,
            response_time_ms=updated_run.response_time_ms,
            prompt_tokens=updated_run.prompt_tokens,
            completion_tokens=updated_run.completion_tokens,
            total_tokens=updated_run.total_tokens,
        )
        if user is not None:
            await self._persist_run_payload(
                run_id=updated_run.ai_generation_run_id,
                payload=resp.model_dump(mode="json"),
            )
        return resp

    def _try_short_answer_fast_path_content(
        self,
        data: AIChatRequest,
        last_assistant: str | None,
        catalog: list[tuple[int, str]],
        *,
        only_if_fully_read: bool = False,
    ) -> str | None:
        """Answer a short reply to the last question without calling the model.

        ``only_if_fully_read`` is for the normal path, where the model is still
        available: a reply that also names an interest or a place ("3 days 2
        nights beaches") carries more than this reader understands, so it goes to
        the model instead of getting a canned answer that drops those words. The
        rescue path, where the model already failed, leaves it off.
        """
        if (
            data.planning_state is None
            or len(data.message.strip()) > 60
            or "?" in data.message
            or match_destinations(data.message, catalog)
        ):
            return None
        if only_if_fully_read:
            intent = resolve_retrieval_intent(
                data.message, locations=[name for _, name in catalog],
            )
            if intent.interest or intent.target_locations or intent.region_wide:
                return None
        answered = {
            field: value
            for field, value in interpret_short_answer(
                data.message,
                data.planning_state,
                _local_today(),
                last_assistant=last_assistant,
            ).items()
            if getattr(data.planning_state, field) != value
        }
        if not answered:
            return None
        try:
            next_state, _ = _merge_and_reconcile_planning_state(
                data.planning_state, answered,
            )
        except ValidationError:
            return None
        next_q = compute_stage(next_state).next_question
        if next_q is None:
            return None
        reply = f"Got it: {describe(answered)}. {next_q}"
        return json.dumps({"chat_response": reply, "intent": "modify_trip"})

    async def chat(
        self,
        *,
        user: User | None,
        data: AIChatRequest,
        guest_key: str | None = None,
    ) -> AIChatResponse:
        """Chat for a signed-in user, or a guest identified by ``guest_key``."""
        if user is None and not guest_key:
            raise ValueError("Guest chat needs a guest_key.")
        chat_started = perf_counter()
        settings = get_settings()
        last_assistant = (
            data.history[-1].content
            if data.history and data.history[-1].role == "assistant"
            else None
        )
        cache_key = _stateless_cache_key(data)
        if cache_key is not None:
            cached_payload = _get_cached_chat_payload(cache_key)
            if cached_payload is not None:
                return await self._respond_synthetic_chat(
                    user=user,
                    guest_key=guest_key,
                    data=data,
                    chat_started=chat_started,
                    model_role=cached_payload["model_role"],
                    model_id=cached_payload["model_id"],
                    chat_response=cached_payload["chat_response"],
                    mode=cached_payload["mode"],
                    retrieved_context_raw=cached_payload["retrieved_context"],
                )

        if settings.ai_fast_path_enabled:
            if _FAST_GREETING_RE.fullmatch(data.message) and (
                data.planning_state is None
                or (
                    not data.history
                    and not data.planning_state.interests
                    and not data.planning_state.destination_ids
                )
            ):
                if data.planning_state is None:
                    return await self._respond_synthetic_chat(
                        user=user,
                        guest_key=guest_key,
                        data=data,
                        chat_started=chat_started,
                        model_role="fastpath",
                        model_id="lakbay-fastpath",
                        chat_response=(
                            "Hey there! I'm Lakbay AI — ask me about Davao Region "
                            "beaches, food, resorts, or tell me your days, party size, "
                            "and budget to plan a trip."
                        ),
                    )
                next_q = compute_stage(data.planning_state).next_question
                greeting = (
                    f"Hey there! Ready to plan your Davao Region trip. {next_q}"
                    if next_q
                    else "Hey there! Tell me what you'd like to explore in the Davao Region."
                )
                return await self._respond_synthetic_chat(
                    user=user,
                    guest_key=guest_key,
                    data=data,
                    chat_started=chat_started,
                    model_role="fastpath",
                    model_id="lakbay-fastpath",
                    chat_response=greeting,
                    planning_content=json.dumps({"chat_response": greeting, "intent": "smalltalk"}),
                    catalog=[],
                )

            if (
                data.planning_state is not None
                and len(data.message.strip()) <= 60
                and "?" not in data.message
            ):
                catalog_fast = await self.ai.list_active_destination_names()
                short_content = self._try_short_answer_fast_path_content(
                    data, last_assistant, catalog_fast, only_if_fully_read=True,
                )
                if short_content is not None:
                    return await self._respond_synthetic_chat(
                        user=user,
                        guest_key=guest_key,
                        data=data,
                        chat_started=chat_started,
                        model_role="fastpath",
                        model_id="lakbay-fastpath",
                        chat_response="",
                        planning_content=short_content,
                        catalog=catalog_fast,
                    )

        selections = self._select_chat_models(
            settings=settings,
            model_role=data.model_role,
            allow_fallback=data.allow_fallback,
        )
        picked_places: list[dict] = []
        picked_names: list[str] = []
        picked_ids: set[int] = set()
        if data.planning_state is not None and data.planning_state.destination_ids:
            picked = await self.ai.list_active_destinations_by_ids(
                list(data.planning_state.destination_ids),
            )
            by_id = {item.destination_id: item for item in picked}
            for destination_id in data.planning_state.destination_ids:
                if destination_id in by_id:
                    dest = by_id[destination_id]
                    picked_ids.add(destination_id)
                    picked_names.append(dest.name)
                    picked_places.append({
                        "destination_id": destination_id,
                        "name": dest.name,
                        "district": dest.district,
                        "category": dest.category,
                        **({"entrance_fee": dest.entrance_fee} if getattr(dest, "entrance_fee", None) else {}),
                        **({"overnight_fee": dest.overnight_fee} if getattr(dest, "overnight_fee", None) else {}),
                        **(
                            {"estimated_cost_php": str(dest.estimated_cost)}
                            if getattr(dest, "estimated_cost", None) is not None and dest.estimated_cost > 0
                            else {}
                        ),
                        **({"operating_hours": dest.operating_hours} if getattr(dest, "operating_hours", None) else {}),
                        **({"estimated_travel_time": dest.estimated_travel_time} if getattr(dest, "estimated_travel_time", None) else {}),
                    })

        rag_matches = []
        retrieval_coverage = {"status": "disabled", "destinations": [], "truncated": False}
        is_picked_short_answer = (
            data.planning_state is not None
            and bool(picked_ids)
            and "?" not in data.message
            and not _asks_to_add(data.message)
            and not _looks_like_browse(data.message)
            and bool(
                interpret_short_answer(
                    data.message,
                    data.planning_state,
                    _local_today(),
                    last_assistant=last_assistant,
                )
            )
        )
        is_picked_plan_command = (
            data.planning_state is not None
            and bool(picked_ids)
            and not _looks_like_question(data.message)
            and not _looks_like_browse(data.message)
            and not _asks_to_add(data.message)
            and bool(_PICKED_PLAN_COMMAND_RX.search(data.message))
        )
        if (
            data.use_rag
            and data.rag_limit > 0
            and not is_picked_short_answer
            and not is_picked_plan_command
        ):
            retriever = VectorRAGRetriever(self.session)
            # Once places are picked, avoid carrying stale earlier destinations from history.
            rag_history = (
                []
                if picked_ids
                else [item.content for item in data.history if item.role == "user"]
            )
            rag_matches = await retriever.retrieve(
                data.message,
                limit=data.rag_limit,
                history=rag_history,
                context=data.context,
            )
            retrieval_coverage = retriever.coverage
            _log_timing("retrieval", chat_started, matches=len(rag_matches))

        retrieved_context = [match.to_prompt_dict() for match in rag_matches]
        support_text = _support_text(data, retrieved_context)
        available_categories = (
            [
                item.model_dump(include={"key", "label", "count", "examples"})
                for item in (await DestinationService(self.session).facets()).categories
            ]
            if data.planning_state is not None
            else None
        )
        messages = build_chat_messages(
            request=data,
            retrieved_context=retrieved_context,
            retrieval_coverage=retrieval_coverage,
            picked_places=picked_places,
            available_categories=available_categories,
        )
        failed_runs: list[dict] = []
        # The last attempt's rate limit, cleared when a later attempt fails for
        # another reason: "busy" is only true if the models were busy.
        rate_limit_error: GroqRateLimitError | None = None

        _reserve_ai_request(user, guest_key, settings)
        for selection in selections:
            run = await self.ai.create_generation_run(
                user_id=user.user_id if user is not None else None,
                request_purpose=(
                    CHAT_REQUEST_PURPOSE if user is not None else GUEST_CHAT_REQUEST_PURPOSE
                ),
                model_role=selection.model_role,
                model_id=selection.model_id,
                prompt_version=(
                    ONBOARDING_CHAT_PROMPT_VERSION
                    if data.is_onboarding
                    else CHAT_PROMPT_VERSION
                ),
                input_summary=_build_chat_input_summary(data),
                fallback_used=selection.fallback_used,
            )
            await self.session.commit()
            await self.session.refresh(run)

            started_at = perf_counter()

            try:
                response_format = (
                    {"type": "json_object"} if data.planning_state is not None else None
                )
                completion = await self.groq_client.create_chat_completion(
                    model=selection.model_id,
                    messages=messages,
                    response_format=response_format,
                    provider=selection.provider,
                    max_tokens=settings.groq_chat_max_tokens,
                    temperature=settings.groq_chat_temperature,
                )
                response_time_ms = _elapsed_ms(started_at)
                prompt_tokens = completion.prompt_tokens
                completion_tokens = completion.completion_tokens
                total_tokens = completion.total_tokens
                json_retry_used = False
                _log_timing(
                    "model", started_at,
                    model=selection.model_id, provider=selection.provider,
                    prompt_tokens=completion.prompt_tokens,
                    completion_tokens=completion.completion_tokens,
                )
                planning_result = None
                validation_status = "not_run"
                if data.planning_state is None:
                    chat_response = _restore_line_breaks(completion.content.strip()) or (
                        "I could not generate a helpful answer just now. "
                        "Please try asking in another way."
                    )
                    catalog = await self.ai.list_active_destination_names()
                    by_place = facts_by_destination(retrieved_context)
                    general_text = _general_text(data)
                    chat_response, _ = ground_figures(
                        chat_response,
                        support_text,
                        general_text=general_text,
                        by_place=by_place,
                        names=catalog,
                    )
                    chat_response, _ = check_claims(
                        chat_response,
                        mode=(
                            settings.claims_check_mode
                            if settings.claims_check_mode != "off"
                            else "enforce"
                        ),
                        message=data.message,
                        support_by_place=by_place,
                        names=catalog,
                        extra_support=general_text,
                    )
                    chat_response = align_text_with_cards(
                        chat_response,
                        cards=[],
                        allowed_ids={
                            match.source_id
                            for match in rag_matches
                            if match.source == "destination"
                        },
                        catalog=catalog,
                        origin_label=getattr(data, "origin_label", None),
                    )
                    chat_response = _sanitize_chat_response(chat_response) or (
                        "I don't have confirmed details for that in Lakbay's records yet."
                    )
                else:
                    last_assistant = (
                        data.history[-1].content
                        if data.history and data.history[-1].role == "assistant"
                        else None
                    )
                    answered_preview = {
                        field: value
                        for field, value in interpret_short_answer(
                            data.message,
                            data.planning_state,
                            _local_today(),
                            last_assistant=last_assistant,
                        ).items()
                        if getattr(data.planning_state, field) != value
                    }
                    parsed_output, _, caller_selection_rejected, _ = (
                        _parse_planning_chat_output_detailed(completion.content)
                    )
                    salvaged_preview = (
                        _salvage_reply(completion.content)
                        if parsed_output is None
                        else None
                    )
                    if (
                        parsed_output is None
                        and salvaged_preview is None
                        and not caller_selection_rejected
                        and not answered_preview
                    ):
                        json_retry_used = True
                        nudge_messages = build_chat_json_retry_nudge_messages(messages)
                        completion = await self.groq_client.create_chat_completion(
                            model=selection.model_id,
                            messages=nudge_messages,
                            response_format={"type": "json_object"},
                            provider=selection.provider,
                            max_tokens=settings.groq_chat_max_tokens,
                            temperature=settings.groq_chat_temperature,
                        )
                        response_time_ms = _elapsed_ms(started_at)
                        prompt_tokens = _sum_tokens(prompt_tokens, completion.prompt_tokens)
                        completion_tokens = _sum_tokens(
                            completion_tokens, completion.completion_tokens
                        )
                        total_tokens = _sum_tokens(total_tokens, completion.total_tokens)
                        _log_timing(
                            "model_retry", started_at,
                            model=selection.model_id, provider=selection.provider,
                            prompt_tokens=completion.prompt_tokens,
                            completion_tokens=completion.completion_tokens,
                        )
                    planning_started = perf_counter()
                    # Recognize a place the traveler named even if the model does not.
                    # Also needed after stops are picked, so a place the traveler names
                    # later can still be recognized by name.
                    catalog = await self.ai.list_active_destination_names()
                    (
                        chat_response,
                        planning_result,
                        validation_status,
                    ) = await _build_planning_chat_result(
                        content=completion.content,
                        data=data,
                        session=self.session,
                        route_service=self.route_service,
                        retrieved_destination_ids={
                            match.source_id
                            for match in rag_matches
                            if match.source == "destination"
                        },
                        # Ordered by relevance, for suggestion cards when the traveler
                        # names a place but no destination is selected yet.
                        named_destination_ids=[
                            match.source_id
                            for match in rag_matches
                            if match.source == "destination"
                        ],
                        requested_locations=list(
                            retrieval_coverage.get("requested_locations") or []
                        ),
                        retrieval_interest=retrieval_coverage.get("interest"),
                        catalog=catalog,
                        support_text=support_text,
                        general_text=_general_text(data),
                        support_by_place=facts_by_destination(retrieved_context),
                    )
                    _log_timing("planning_total", planning_started)
                updated_run = await self.ai.update_generation_run(
                    run,
                    status="succeeded",
                    validation_status=validation_status,
                    response_time_ms=response_time_ms,
                    prompt_tokens=prompt_tokens,
                    completion_tokens=completion_tokens,
                    total_tokens=total_tokens,
                    output_summary={
                        "response_length": len(chat_response),
                        "retrieved_context_count": len(retrieved_context),
                        "planning_update_status": (
                            planning_result.update_status if planning_result else None
                        ),
                        "planning_input_revision": (
                            planning_result.input_revision if planning_result else None
                        ),
                        **({"json_retry_used": True} if json_retry_used else {}),
                    },
                )
                await self.session.commit()
                await self.session.refresh(updated_run)

                _log_timing("chat_total", chat_started)
                response_context = [
                    match.to_response_dict() for match in rag_matches
                ]
                mode = "rag_chat" if retrieved_context else "chat"
                if (
                    cache_key is not None
                    and data.planning_state is None
                    and chat_response != NO_DATA_ANSWER
                ):
                    _store_cached_chat_payload(
                        cache_key,
                        {
                            "chat_response": chat_response,
                            "mode": mode,
                            "model_role": updated_run.model_role,
                            "model_id": updated_run.model_id,
                            "retrieved_context": response_context,
                        },
                    )
                resp = AIChatResponse(
                    chat_response=chat_response,
                    mode=mode,
                    model_role=updated_run.model_role,
                    model_id=updated_run.model_id,
                    ai_generation_run_id=updated_run.ai_generation_run_id,
                    retrieved_context=response_context,
                    planning=planning_result,
                    response_time_ms=updated_run.response_time_ms,
                    prompt_tokens=updated_run.prompt_tokens,
                    completion_tokens=updated_run.completion_tokens,
                    total_tokens=updated_run.total_tokens,
                )
                if user is not None:
                    await self._persist_run_payload(
                        run_id=updated_run.ai_generation_run_id,
                        payload=resp.model_dump(mode="json"),
                    )
                return resp
            except GroqClientError as exc:
                updated_run = await self.ai.update_generation_run(
                    run,
                    status="failed",
                    validation_status="not_run",
                    response_time_ms=_elapsed_ms(started_at),
                    error_message=exc.message,
                )
                await self.session.commit()
                await self.session.refresh(updated_run)
                # Try the next provider/model before giving up.
                rate_limit_error = exc if isinstance(exc, GroqRateLimitError) else None
                failed_runs.append(
                    {
                        "ai_generation_run_id": updated_run.ai_generation_run_id,
                        "model_role": updated_run.model_role,
                        "model_id": updated_run.model_id,
                        "error_message": updated_run.error_message,
                    }
                )

        if rate_limit_error is not None:
            rescued = await self._try_deterministic_429_rescue(
                user=user,
                guest_key=guest_key,
                data=data,
                chat_started=chat_started,
                last_assistant=last_assistant,
                rag_matches=rag_matches,
                retrieval_coverage=retrieval_coverage,
                picked_names=picked_names,
                picked_ids=picked_ids,
            )
            if rescued is not None:
                return rescued
            raise _groq_rate_limit_response(rate_limit_error) from rate_limit_error

        raise LakbayAPIError(
            "AI chat failed.",
            code="ai_chat_failed",
            status_code=status.HTTP_502_BAD_GATEWAY,
            details={"model_runs": failed_runs},
        )

    async def _try_deterministic_429_rescue(
        self,
        *,
        user: Any,
        guest_key: str | None,
        data: AIChatRequest,
        chat_started: float,
        last_assistant: str,
        rag_matches: list[Any],
        retrieval_coverage: dict[str, Any],
        picked_names: list[str] | None = None,
        picked_ids: set[int] | None = None,
    ) -> AIChatResponse | None:
        catalog = await self.ai.list_active_destination_names()
        planning_state = data.planning_state
        resolved_picked_ids = (
            set(picked_ids)
            if picked_ids is not None
            else (set(planning_state.destination_ids) if planning_state else set())
        )
        resolved_picked_names = list(picked_names or [])
        if planning_state is not None and planning_state.destination_ids and not resolved_picked_names:
            id_to_name = dict(catalog)
            resolved_picked_names = [
                id_to_name[did]
                for did in planning_state.destination_ids
                if did in id_to_name
            ]

        if planning_state is not None:
            rescue_content = self._try_short_answer_fast_path_content(
                data, last_assistant, catalog,
            )
            if rescue_content is not None:
                return await self._respond_synthetic_chat(
                    user=user,
                    guest_key=guest_key,
                    data=data,
                    chat_started=chat_started,
                    model_role="fastpath",
                    model_id="lakbay-fastpath",
                    chat_response="",
                    rag_matches=rag_matches,
                    retrieval_coverage=retrieval_coverage,
                    planning_content=rescue_content,
                    catalog=catalog,
                )

            is_question = _looks_like_question(data.message)
            is_browse = _looks_like_browse(data.message)
            if not is_question and pick_named_destinations(data.message, catalog):
                return await self._respond_synthetic_chat(
                    user=user,
                    guest_key=guest_key,
                    data=data,
                    chat_started=chat_started,
                    model_role="fastpath",
                    model_id="lakbay-fastpath",
                    chat_response="",
                    rag_matches=rag_matches,
                    retrieval_coverage=retrieval_coverage,
                    planning_content=json.dumps({"chat_response": "", "intent": "plan_trip"}),
                    catalog=catalog,
                )

            requested_locations = [
                str(loc).strip()
                for loc in (retrieval_coverage.get("requested_locations") or [])
                if str(loc).strip()
            ]
            retrieval_interest = retrieval_coverage.get("interest")
            msg_lower = data.message.lower()
            explicit_browse = (
                is_browse
                or bool(retrieval_interest)
                or any(kw in msg_lower for kw in ("show ", "suggest", "recommend"))
            )
            specific_rag_question = (
                (is_question or bool(_INFO_QUERY_RX.search(data.message)))
                and not explicit_browse
                and bool(rag_matches)
                and _message_mentions_rag_match(data.message, rag_matches, resolved_picked_ids)
            )
            if not specific_rag_question and (
                explicit_browse
                or bool(requested_locations)
                or (planning_state.interests and not resolved_picked_ids and not rag_matches)
            ):
                categories = (
                    [str(retrieval_interest)]
                    if retrieval_interest
                    else list(planning_state.interests or [])[:3]
                )
                synthetic = json.dumps({
                    "chat_response": "Here are matching spots from Lakbay's catalog:",
                    "intent": "show_places",
                    "place_query": {
                        "categories": categories,
                        "province": requested_locations[0] if requested_locations else None,
                        "limit": 5,
                    },
                })
                return await self._respond_synthetic_chat(
                    user=user,
                    guest_key=guest_key,
                    data=data,
                    chat_started=chat_started,
                    model_role="fastpath",
                    model_id="lakbay-fastpath",
                    chat_response="",
                    rag_matches=rag_matches,
                    retrieval_coverage=retrieval_coverage,
                    planning_content=synthetic,
                    catalog=catalog,
                )

            if specific_rag_question:
                rag_reply = _format_rag_rescue_reply(rag_matches)
                if rag_reply:
                    return await self._respond_synthetic_chat(
                        user=user,
                        guest_key=guest_key,
                        data=data,
                        chat_started=chat_started,
                        model_role="fastpath",
                        model_id="lakbay-fastpath",
                        chat_response="",
                        rag_matches=rag_matches,
                        retrieval_coverage=retrieval_coverage,
                        planning_content=json.dumps({"chat_response": rag_reply, "intent": "question"}),
                        catalog=catalog,
                    )

            if resolved_picked_names:
                names_summary = _format_picked_names(resolved_picked_names)
                next_q = compute_stage(planning_state).next_question
                reply = (
                    f"You have {names_summary} in your plan. {next_q}"
                    if next_q
                    else f"Your plan with {names_summary} is ready — tap Plan ({len(resolved_picked_names)}) or Build itinerary now to view your routes."
                )
                return await self._respond_synthetic_chat(
                    user=user,
                    guest_key=guest_key,
                    data=data,
                    chat_started=chat_started,
                    model_role="fastpath",
                    model_id="lakbay-fastpath",
                    chat_response="",
                    rag_matches=[],
                    retrieval_coverage={"status": "disabled", "destinations": [], "truncated": False},
                    planning_content=json.dumps({"chat_response": reply, "intent": "plan_trip"}),
                    catalog=catalog,
                )

        if planning_state is None and rag_matches:
            rag_reply = _format_rag_rescue_reply(rag_matches)
            if rag_reply:
                return await self._respond_synthetic_chat(
                    user=user,
                    guest_key=guest_key,
                    data=data,
                    chat_started=chat_started,
                    model_role="fastpath",
                    model_id="lakbay-fastpath",
                    chat_response=rag_reply,
                    rag_matches=rag_matches,
                    retrieval_coverage=retrieval_coverage,
                    planning_content=None,
                    catalog=catalog,
                )

        return None

    @staticmethod
    def _build_model_chain(
        *,
        settings: Settings,
        model_role: str,
        allow_fallback: bool,
        for_itinerary: bool,
        prefer_fallback_llm: bool,
        missing_message: str,
    ) -> list[ModelSelection]:
        primary = select_primary_model(settings=settings, model_role=model_role)
        preferred = (
            select_fallback_llm_models(settings=settings, fallback_used=False)
            if prefer_fallback_llm
            else []
        )
        if preferred:
            selections = list(preferred)
            if allow_fallback and primary is not None:
                selections.append(
                    ModelSelection(
                        model_role=primary.model_role,
                        model_id=primary.model_id,
                        fallback_used=True,
                        provider=primary.provider,
                    )
                )
                for fb in select_fallback_models(
                    settings=settings,
                    primary_model_id=primary.model_id,
                    for_itinerary=for_itinerary,
                ):
                    if fb.provider != "fallback_llm":
                        selections.append(fb)
            return selections

        if primary is None:
            raise LakbayAPIError(
                missing_message,
                code="ai_model_not_configured",
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            )

        selections = [primary]
        if allow_fallback:
            selections.extend(
                select_fallback_models(
                    settings=settings,
                    primary_model_id=primary.model_id,
                    for_itinerary=for_itinerary,
                )
            )
        return selections

    def _select_models(
        self,
        *,
        settings: Settings,
        data: AIItineraryGenerateRequest,
    ) -> list[ModelSelection]:
        if data.compare_models:
            if not settings.ai_model_comparison_enabled:
                raise LakbayAPIError(
                    "AI model comparison is disabled.",
                    code="ai_model_comparison_disabled",
                    status_code=status.HTTP_400_BAD_REQUEST,
                )

            comparison_models = select_comparison_models(settings=settings)

            if len(comparison_models) < 2:
                raise LakbayAPIError(
                    "At least two comparison models must be configured.",
                    code="ai_comparison_models_not_configured",
                    status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                )

            return comparison_models

        return self._build_model_chain(
            settings=settings,
            model_role=data.model_role,
            allow_fallback=data.allow_fallback,
            for_itinerary=True,
            prefer_fallback_llm=settings.fallback_llm_primary_for_itineraries,
            missing_message="A Groq model is not configured for itinerary generation.",
        )

    async def trip_draft(
        self,
        *,
        user: User | None,
        data: AITripDraftRequest,
        guest_key: str | None = None,
    ) -> AITripDraftResponse:
        """Quick structured trip draft for onboarding and prompt-to-trip flows."""
        if user is None and not guest_key:
            raise ValueError("A guest trip draft needs a guest_key.")
        settings = get_settings()
        selections = self._select_chat_models(
            settings=settings, model_role="default", allow_fallback=True,
        )
        active_dest_result = await self.session.execute(
            select(Destination)
            .where(Destination.is_active.is_(True))
            .order_by(Destination.destination_id)
        )
        active_destinations = list(active_dest_result.scalars().all())
        acc_result = await self.session.execute(
            select(Accommodation).where(Accommodation.is_available.is_(True))
        )
        available_accommodations = list(acc_result.scalars().all())
        tr_result = await self.session.execute(
            select(Transportation).where(Transportation.is_available.is_(True))
        )
        available_transportations = list(tr_result.scalars().all())
        names = [dest.name for dest in active_destinations]
        network = (
            network_from_links(await SeaLinkRepository(self.session).list_active_links())
            if len(active_destinations) >= 2
            else None
        )
        catalog_facts = [
            {
                "name": dest.name,
                "district": dest.district,
                "category": dest.category,
                **(
                    {"estimated_cost": str(dest.estimated_cost)}
                    if getattr(dest, "estimated_cost", None) is not None and dest.estimated_cost > 0
                    else {}
                ),
                **({"entrance_fee": dest.entrance_fee} if getattr(dest, "entrance_fee", None) else {}),
                **({"overnight_fee": dest.overnight_fee} if getattr(dest, "overnight_fee", None) else {}),
                **({"operating_hours": dest.operating_hours} if getattr(dest, "operating_hours", None) else {}),
                **({"estimated_travel_time": dest.estimated_travel_time} if getattr(dest, "estimated_travel_time", None) else {}),
            }
            for dest in active_destinations[:TRIP_DRAFT_CATALOG_LIMIT]
        ]
        messages = build_trip_draft_messages(
            request=data,
            catalog_names=names[:TRIP_DRAFT_CATALOG_LIMIT],
            catalog_facts=catalog_facts,
        )
        # As in chat: one request for the traveler, and "busy" only when the last
        # model to fail was rate-limited.
        rate_limit_error: GroqRateLimitError | None = None
        _reserve_ai_request(user, guest_key, settings)
        for selection in selections:
            run = await self.ai.create_generation_run(
                user_id=user.user_id if user is not None else None,
                request_purpose=(
                    TRIP_DRAFT_REQUEST_PURPOSE if user is not None
                    else GUEST_TRIP_DRAFT_REQUEST_PURPOSE
                ),
                model_role=selection.model_role,
                model_id=selection.model_id,
                prompt_version=TRIP_DRAFT_PROMPT_VERSION,
                input_summary={
                    "message_length": len(data.message),
                    "history_count": len(data.history),
                    "has_coordinates": data.user_lat is not None,
                    "language": data.language,
                },
                fallback_used=selection.fallback_used,
            )
            await self.session.commit()
            started_at = perf_counter()
            try:
                completion = await self.groq_client.create_chat_completion(
                    model=selection.model_id,
                    messages=messages,
                    response_format={"type": "json_object"},
                    provider=selection.provider,
                    max_tokens=settings.groq_chat_max_tokens,
                    temperature=settings.groq_chat_temperature,
                )
            except GroqClientError as exc:
                await self.ai.update_generation_run(
                    run, status="failed", validation_status="not_run",
                    response_time_ms=_elapsed_ms(started_at), error_message=exc.message,
                )
                await self.session.commit()
                rate_limit_error = exc if isinstance(exc, GroqRateLimitError) else None
                continue

            draft = _parse_trip_draft(completion.content)
            if draft is not None and active_destinations:
                draft = _ground_trip_draft(
                    draft,
                    active_destinations,
                    network=network,
                    request_text=data.message,
                    accommodations=available_accommodations,
                    transportations=available_transportations,
                )
            await self.ai.update_generation_run(
                run,
                status="succeeded" if draft is not None else "failed",
                validation_status="valid" if draft is not None else "invalid",
                response_time_ms=_elapsed_ms(started_at),
                prompt_tokens=completion.prompt_tokens,
                completion_tokens=completion.completion_tokens,
                total_tokens=completion.total_tokens,
                error_message=None if draft is not None else "Draft was not valid JSON.",
            )
            await self.session.commit()
            if draft is not None:
                return AITripDraftResponse(
                    draft=draft, model_id=selection.model_id, provider=selection.provider,
                )

        if rate_limit_error is not None:
            raise _groq_rate_limit_response(rate_limit_error) from rate_limit_error
        raise LakbayAPIError(
            "AI trip draft failed.",
            code="ai_trip_draft_failed",
            status_code=status.HTTP_502_BAD_GATEWAY,
        )

    def _select_chat_models(
        self,
        *,
        settings: Settings,
        model_role: str,
        allow_fallback: bool,
    ) -> list[ModelSelection]:
        return self._build_model_chain(
            settings=settings,
            model_role=model_role,
            allow_fallback=allow_fallback,
            for_itinerary=False,
            prefer_fallback_llm=settings.fallback_llm_primary_for_chat,
            missing_message="A Groq model is not configured for AI chat.",
        )

    async def _run_model_generation(
        self,
        *,
        user: User | None,
        guest_key: str | None = None,
        data: AIItineraryGenerateRequest,
        selection: ModelSelection,
        messages: list[dict[str, str]],
        catalog: AIItineraryCatalog,
        option_count: int,
        planning_preview: PlanningPreviewResponse | None = None,
        geo_analytics_context: dict | None = None,
        quality_warnings: list[str] | None = None,
        destinations: list[Destination] | None = None,
    ) -> AIModelRunResult:
        settings = get_settings()
        run = await self.ai.create_generation_run(
            user_id=user.user_id if user is not None else None,
            request_purpose=(
                REQUEST_PURPOSE
                if user is not None
                else GUEST_ITINERARY_REQUEST_PURPOSE
            ),
            model_role=selection.model_role,
            model_id=selection.model_id,
            prompt_version=(
                PLANNING_PROMPT_VERSION if planning_preview is not None else PROMPT_VERSION
            ),
            input_summary=_build_input_summary(data),
            fallback_used=selection.fallback_used,
        )
        await self.session.commit()
        await self.session.refresh(run)

        started_at = perf_counter()
        json_retry_used = False

        try:
            completion = await self.groq_client.create_chat_completion(
                model=selection.model_id,
                messages=messages,
                response_format=ITINERARY_RESPONSE_FORMAT,
                provider=selection.provider,
                max_tokens=settings.groq_itinerary_max_tokens,
                max_rate_limit_wait_seconds=settings.groq_itinerary_rate_limit_max_wait_seconds,
            )
            prompt_tokens = completion.prompt_tokens
            completion_tokens = completion.completion_tokens
            total_tokens = completion.total_tokens
            try:
                options = parse_and_validate_itinerary_output(
                    content=completion.content,
                    catalog=catalog,
                )
            except AIOutputInvalidJsonError:
                json_retry_used = True
                nudge_messages = build_json_retry_nudge_messages(messages)
                completion = await self.groq_client.create_chat_completion(
                    model=selection.model_id,
                    messages=nudge_messages,
                    response_format=ITINERARY_RESPONSE_FORMAT,
                    provider=selection.provider,
                    max_tokens=settings.groq_itinerary_max_tokens,
                    max_rate_limit_wait_seconds=settings.groq_itinerary_rate_limit_max_wait_seconds,
                )
                prompt_tokens = _sum_tokens(prompt_tokens, completion.prompt_tokens)
                completion_tokens = _sum_tokens(completion_tokens, completion.completion_tokens)
                total_tokens = _sum_tokens(total_tokens, completion.total_tokens)
                options = parse_and_validate_itinerary_output(
                    content=completion.content,
                    catalog=catalog,
                )
            response_time_ms = _elapsed_ms(started_at)
            if destinations:
                options = _hydrate_option_coordinates(
                    options=options,
                    destinations=destinations,
                )
                options = _scrub_itinerary_options(
                    options=options,
                    destinations=destinations,
                    request_text=f"{getattr(data, 'title', None) or ''} {data.total_budget} {data.traveler_count}",
                    accommodations=(
                        planning_preview.accommodation_options
                        if planning_preview is not None
                        else None
                    ),
                    transportations=(
                        planning_preview.transport_options
                        if planning_preview is not None
                        else None
                    ),
                )
            options = [
                option.model_copy(update={"quality_warnings": list(quality_warnings or [])})
                for option in options
            ]
            if data.strict_budget_filter:
                options = _apply_strict_budget_filter(
                    options=options,
                    total_budget=Decimal(data.total_budget),
                )
            updated_run = await self.ai.update_generation_run(
                run,
                status="succeeded",
                validation_status="valid",
                response_time_ms=response_time_ms,
                prompt_tokens=prompt_tokens,
                completion_tokens=completion_tokens,
                total_tokens=total_tokens,
                output_summary={
                    "option_count": len(options),
                    "minimum_option_count": option_count,
                    **({"json_retry_used": True} if json_retry_used else {}),
                    **({
                        "options": [option.model_dump(mode="json") for option in options],
                        "planning_preview": planning_preview.model_dump(mode="json"),
                        "geo_analytics_context": geo_analytics_context,
                    } if planning_preview is not None else {}),
                },
            )
            await self.session.commit()
            await self.session.refresh(updated_run)

            return _build_run_result(run=updated_run, options=options)
        except AIOutputValidationError as exc:
            failure_cause = (
                "invalid_json"
                if isinstance(exc, AIOutputInvalidJsonError)
                else "validation_failed"
            )
            updated_run = await self.ai.update_generation_run(
                run,
                status="failed",
                validation_status="invalid",
                response_time_ms=_elapsed_ms(started_at),
                error_message=exc.message,
                output_summary={
                    "validation_errors": exc.details,
                    "failure_cause": failure_cause,
                    **({"json_retry_used": True} if json_retry_used else {}),
                },
            )
            await self.session.commit()
            await self.session.refresh(updated_run)

            return _build_run_result(run=updated_run, options=[])
        except GroqClientError as exc:
            updated_run = await self.ai.update_generation_run(
                run,
                status="failed",
                validation_status="not_run",
                response_time_ms=_elapsed_ms(started_at),
                error_message=exc.message,
                output_summary={"failure_cause": _classify_groq_error(exc)},
            )
            await self.session.commit()
            await self.session.refresh(updated_run)

            if isinstance(exc, GroqRateLimitError):
                raise _groq_rate_limit_response(exc) from exc

            return _build_run_result(run=updated_run, options=[])


def _hydrate_option_coordinates(
    *,
    options: list[AIItineraryOption],
    destinations: list[Destination],
) -> list[AIItineraryOption]:
    """Attach verified catalog coordinates & island metadata to every activity."""
    if not destinations:
        return options
    by_id = {dest.destination_id: dest for dest in destinations}
    catalog_pairs = [(dest.destination_id, dest.name) for dest in destinations]
    fallback_dest = destinations[0]
    hydrated_options: list[AIItineraryOption] = []

    for option in options:
        last_known = fallback_dest
        hydrated_days = []
        for day in sorted(option.days, key=lambda item: item.day):
            resolved_acts = []
            for activity in day.activities:
                dest = (
                    by_id.get(activity.destination_id)
                    if activity.destination_id is not None
                    else None
                )
                if dest is None:
                    matched = pick_single_destination(activity.title, catalog_pairs)
                    if matched is not None:
                        dest = by_id.get(matched.destination_id)
                if dest is not None:
                    last_known = dest
                resolved_acts.append((activity, dest))

            day_fallback = next((d for _, d in resolved_acts if d is not None), last_known)
            current_anchor = day_fallback
            updated_acts = []
            for activity, dest in resolved_acts:
                anchor = dest or current_anchor
                if dest is not None:
                    current_anchor = dest
                updated_acts.append(
                    activity.model_copy(
                        update={
                            "destination_id": (
                                dest.destination_id if dest is not None else activity.destination_id
                            ),
                            "lat": float(anchor.lat),
                            "lng": float(anchor.lng),
                            "island_group": getattr(anchor, "island_group", None),
                            "destination_name": anchor.name if dest is not None else None,
                        }
                    )
                )
            hydrated_days.append(day.model_copy(update={"activities": updated_acts}))
        hydrated_options.append(option.model_copy(update={"days": hydrated_days}))
    return hydrated_options


def _itinerary_quality_warnings(
    *,
    destinations: list[Destination],
    transportations: list[Transportation],
    traveler_count: int,
    planning_preview: PlanningPreviewResponse | None,
) -> list[str]:
    warnings: list[str] = []
    for destination in destinations:
        if getattr(destination, "hours_verified_at", None) is None:
            warnings.append(
                f"Current opening hours for {destination.name} are not verified by Lakbay; "
                "confirm before traveling."
            )
        access_text = " ".join(
            part for part in (destination.description, destination.how_to_get_there) if part
        )
        if re.search(r"\b(ferry|boat)\b", access_text, flags=re.IGNORECASE):
            has_priced_ferry = any(
                transportation.destination_id == destination.destination_id
                and transportation.charging_unit is not None
                and re.search(
                    r"\b(ferry|boat)\b",
                    " ".join((transportation.vehicle_type, transportation.transport_mode)),
                    flags=re.IGNORECASE,
                )
                for transportation in transportations
            )
            if not has_priced_ferry:
                warnings.append(
                    f"The ferry or boat fare for {destination.name} has no selected "
                    "catalog rate with a known charging unit; confirm and add this cost."
                )

    if traveler_count > 1:
        warnings.append(
            f"AI costs are draft estimates; confirm the full cost for {traveler_count} travelers."
        )
    if planning_preview is None:
        warnings.append(
            "Travel times and visitor arrival access have not been checked against a route."
        )
    return warnings


def _build_catalog_payload(
    *,
    destinations: list[Destination],
    accommodations: list[Accommodation],
    transportations: list[Transportation],
) -> dict:
    return {
        "destinations": [
            {
                "destination_id": destination.destination_id,
                "name": destination.name,
                "description": destination.description,
                "district": destination.district,
                "location": destination.location,
                "category": destination.category,
                "vibes": destination.vibes,
                "activities": destination.activities,
                "lat": destination.lat,
                "lng": destination.lng,
                "arrival_lat": destination.arrival_lat,
                "arrival_lng": destination.arrival_lng,
                "route_ready": destination.route_ready,
                "estimated_cost": (
                    str(destination.estimated_cost)
                    if destination.estimated_cost is not None else None
                ),
                "entrance_fee": destination.entrance_fee,
                "overnight_fee": destination.overnight_fee,
                "operating_hours": destination.operating_hours,
                "best_time_to_visit": destination.best_time_to_visit,
                "how_to_get_there": destination.how_to_get_there,
                "estimated_travel_time": destination.estimated_travel_time,
                "travel_notes": destination.travel_notes,
                "what_to_bring": destination.what_to_bring,
                "difficulty_level": destination.difficulty_level,
                "stay_duration_type": destination.stay_duration_type,
            }
            for destination in destinations
        ],
        "accommodations": [
            {
                "accommodation_id": accommodation.accommodation_id,
                "destination_id": accommodation.destination_id,
                "name": accommodation.name,
                "room_type": accommodation.room_type,
                "price": str(accommodation.price),
                "currency": accommodation.currency,
                "charging_unit": accommodation.charging_unit,
                "capacity": accommodation.capacity,
                "description": accommodation.description,
            }
            for accommodation in accommodations
        ],
        "transportations": [
            {
                "transportation_id": transportation.transportation_id,
                "destination_id": transportation.destination_id,
                "vehicle_type": transportation.vehicle_type,
                "transport_mode": transportation.transport_mode,
                "route_from": transportation.route_from,
                "route_to": transportation.route_to,
                "price": str(transportation.price),
                "currency": transportation.currency,
                "charging_unit": transportation.charging_unit,
                "duration_minutes": transportation.duration_minutes,
                "duration_text": transportation.duration_text,
                "notes": transportation.notes,
            }
            for transportation in transportations
        ],
    }


def _build_input_summary(data: AIItineraryGenerateRequest) -> dict:
    return {
        "total_budget": str(data.total_budget),
        "traveler_count": data.traveler_count,
        "day_count": data.day_count,
        "destination_ids": list(data.destination_ids),
        "accommodation_ids": list(data.accommodation_ids),
        "transportation_ids": list(data.transportation_ids),
        "interests": list(data.interests),
        "travel_style": data.travel_style,
        "language": data.language,
        "compare_models": data.compare_models,
        "planning_enabled": data.planning_state is not None,
        "input_revision": data.input_revision if data.planning_state is not None else None,
    }


def _validate_generation_planning_state(
    data: AIItineraryGenerateRequest,
    preview: PlanningPreviewResponse,
) -> None:
    state = preview.state
    selected_transport_ids = {
        option.transportation_id for option in preview.transport_options
        if option.selected and option.transportation_id is not None
    }
    if preview.selection_problems:
        raise LakbayAPIError(
            "Review planning selections before generating an itinerary.",
            code="planning_selection_invalid",
            status_code=status.HTTP_400_BAD_REQUEST,
            details={"selection_problems": [item.model_dump() for item in preview.selection_problems]},
        )
    if preview.budget.minimum_over_budget_amount > 0:
        raise LakbayAPIError(
            "The selected plan already exceeds the budget estimate.",
            code="planning_over_budget",
            status_code=status.HTTP_409_CONFLICT,
        )
    if (
        data.destination_ids != state.destination_ids
        or set(data.accommodation_ids) != set(state.selected_accommodation_ids)
        or set(data.transportation_ids) != selected_transport_ids
        or data.traveler_count != state.traveler_count
        or data.day_count != state.day_count
        or data.total_budget != preview.whole_trip_budget
    ):
        raise LakbayAPIError(
            "AI generation inputs must match the selected planning preview.",
            code="planning_input_mismatch",
            status_code=status.HTTP_400_BAD_REQUEST,
        )


def _build_chat_input_summary(data: AIChatRequest) -> dict:
    return {
        "message_preview": data.message[:500],
        "message_length": len(data.message),
        "history_count": len(data.history),
        "context_keys": sorted((data.context or {}).keys()),
        "model_role": data.model_role,
        "language": data.language,
        "use_rag": data.use_rag,
        "rag_limit": data.rag_limit,
        "planning_enabled": data.planning_state is not None,
        "input_revision": data.input_revision if data.planning_state is not None else None,
        "is_onboarding": data.is_onboarding,
    }


# With stops already picked, "more" requests show a short list, not a full row.
MORE_WITH_PICKS = 3

# Questions the app answers with its own buttons (they send a structured answer).
# While one of these is the next question, the model's own quick replies would be
# a second, broken set of buttons, so none are offered.
STRUCTURED_QUESTIONS = frozenset({"activity_level", "travel_start_date", "prefers_quiet"})

# Appended when the model names a destination that is not in the catalog context.
UNMATCHED_DESTINATION_NOTE = (
    "\n\nI couldn't match that destination to an active "
    "Lakbay catalog entry, so I kept your current destination selection. "
    "Choose a destination from the preview or clarify the place."
)

_ADD_WORDS = re.compile(
    r"\b(add|include|put|insert|idagdag|dugang|dagdag)\b", re.IGNORECASE,
)
_AFFIRMATION_CONFIRM = re.compile(
    r"^\s*(?:yes|yeah|yep|sure|ok|okay|confirm|yes,?\s*add\s*them|add\s*them|"
    r"proceed(?:\s+to\s+plan)?|go\s+ahead|do\s+it)[\s.!]*$",
    re.IGNORECASE,
)
_PLAN_REQUEST_WORDS = re.compile(
    r"\b(plan|trip|itinerary|include|add|visit|stay)\b", re.IGNORECASE,
)
_CATALOG_ID_LEAK = re.compile(r"\bcatalog\s+ids?\b", re.IGNORECASE)


def _sanitize_chat_response(text: str) -> str:
    """Normalize non-breaking punctuation and remove internal catalog-ID leaks."""
    if not text:
        return text
    cleaned = text.replace("\u2011", "-").replace("\u202f", " ")
    if _CATALOG_ID_LEAK.search(cleaned):
        kept: list[str] = []
        for sentence in re.split(r"(?<=[.!?])\s+", cleaned):
            s = sentence.strip()
            if not s or _CATALOG_ID_LEAK.search(s):
                continue
            kept.append(s)
        cleaned = " ".join(kept).strip()
    return cleaned


def _asks_to_add(message: str) -> bool:
    return _ADD_WORDS.search(message) is not None


_PLAN_REQUEST = re.compile(
    r"\b(?:start planning|(?:let'?s|lets|please|go ahead and)\s+plan"
    r"|plan\s+(?:it|this|that|my|our|the)\b"
    r"|(?:build|make|create|generate)\s+(?:it|this|that|my|our|the|an?)?\s*(?:trip|itinerary|plan)\b)",
    re.IGNORECASE,
)
_YES_ONLY = re.compile(
    r"(?:yes|yeah|yep|sure|ok|okay|go ahead|do it|yes please|please do)[\s.!]*", re.IGNORECASE,
)
_OFFERED_PLANNING = re.compile(r"\bstart planning\b|\bplan (?:the|your|this)\b", re.IGNORECASE)
_NOT_A_GO_AHEAD = re.compile(r"\b(?:more|another|other|instead)\b", re.IGNORECASE)
PLAN_NOW_REPLY = "Planning your trip now."


def _is_go_ahead(data: AIChatRequest) -> bool:
    """The traveler clearly asks to build the trip now ("Let's plan this trip", or "yes"
    to the assistant's own offer to start planning). Asking to add or see more places,
    or a question about planning, is not one."""
    message = data.message.strip()
    if _asks_to_add(message) or _NOT_A_GO_AHEAD.search(message):
        return False
    if _PLAN_REQUEST.search(message):
        return _QUESTION_START.match(message) is None
    if _YES_ONLY.fullmatch(message) and data.history and data.history[-1].role == "assistant":
        return _OFFERED_PLANNING.search(data.history[-1].content) is not None
    return False


def _state_with_destinations(state: PlanningState, ids: list[int]) -> PlanningState:
    """The state with these stops; choices tied to the old stops are cleared."""
    values = state.model_dump()
    if state.route_preferences is not None and state.route_preferences.road_access_confirmed:
        values["route_preferences"] = None
    values.update(
        selected_transport_option_ids=[],
        selected_activity_option_ids=[],
        selected_accommodation_ids=[],
        cost_allowances=[],
        transport_pricing=[],
        accommodation_pricing=[],
        age_pricing_rules=[],
        destination_ids=ids,
    )
    return PlanningState.model_validate(values)


async def _named_place_cards(
    session: AsyncSession,
    destination_ids: list[int],
    *,
    travel_mode: str,
    reason: str,
    matched_fields: list[str] | None = None,
) -> list[PlanningRecommendationItem]:
    """Selectable cards for places the traveler named, in the order given."""
    named = await AIItineraryRepository(session).list_active_destinations_by_ids(
        list(dict.fromkeys(destination_ids)),
    )
    by_id = {item.destination_id: item for item in named}
    return [
        PlanningRecommendationItem(
            destination_id=by_id[i].destination_id,
            name=by_id[i].name,
            district=by_id[i].district,
            category=by_id[i].category,
            image_url=by_id[i].image_url,
            lat=by_id[i].lat,
            lng=by_id[i].lng,
            estimated_cost=by_id[i].estimated_cost,
            score=0.0,
            matched_fields=matched_fields or ["location"],
            reasons=[reason],
            travel_mode=travel_mode,
        )
        for i in dict.fromkeys(destination_ids)
        if i in by_id
    ]


async def _add_confirmation(
    session: AsyncSession,
    destination_ids: list[int],
    *,
    newly_added_count: int = 1,
) -> str:
    """Server-written reply after a place (or places) the traveler named was added."""
    found = await AIItineraryRepository(session).list_active_destinations_by_ids(
        list(destination_ids),
    )
    names_by_id = {item.destination_id: item.name for item in found}
    names = [names_by_id[i] for i in destination_ids if i in names_by_id]
    if not names:
        return "Added to your plan. Want to add more or start planning?"
    added_slice = names[-newly_added_count:] if newly_added_count > 1 else [names[-1]]
    added = ", ".join(added_slice)
    count = len(names)
    stops = "stop" if count == 1 else "stops"
    if len(added_slice) < count:
        return (
            f"Added {added}: that makes {count} {stops} in your plan ({', '.join(names)}). "
            "Want to add more or start planning?"
        )
    return (
        f"Added {added}: that makes {count} {stops} in your plan. "
        "Want to add more or start planning?"
    )


async def _build_planning_chat_result(
    *,
    content: str,
    data: AIChatRequest,
    session: AsyncSession,
    route_service: RouteService | None,
    retrieved_destination_ids: set[int],
    named_destination_ids: list[int] | None = None,
    requested_locations: list[str] | None = None,
    retrieval_interest: str | None = None,
    catalog: list[tuple[int, str]] | None = None,
    support_text: str | None = None,
    general_text: str | None = None,
    support_by_place: dict[int, str] | None = None,
) -> tuple[str, AIPlanningChatResult, str]:
    assert data.planning_state is not None
    current_state = data.planning_state
    output, rejected_fields, caller_selection_rejected, stripped_benign = (
        _parse_planning_chat_output_detailed(content)
    )
    fallback_response = _build_recovery_reply(
        current_state,
        caller_selection_rejected=caller_selection_rejected,
    )
    # Details the model guessed (never said by the traveler) are dropped, not blamed.
    unconfirmed_fields: list[str] = []
    if output is not None:
        output, unconfirmed_fields = _reject_unconfirmed_trip_details(output, data)

    # When the model ignored the JSON format but still wrote a usable answer, the
    # traveler gets that answer; nothing in the plan is changed from it.
    salvaged = _salvage_reply(content) if output is None else None
    if output is None:
        # So an unusable reply can be understood later (the traveler never sees this).
        _timing_log.warning(
            "planning chat reply not usable (salvaged=%s): %s",
            bool(salvaged), (content or "")[:500].replace("\n", " "),
        )
    update_status = "no_changes" if salvaged else "invalid_output"
    validation_status = "invalid"
    chat_response = salvaged or fallback_response
    changes_json: dict = {}
    next_state = current_state
    if output is not None:
        # The recovered output is validated before use; the run table's
        # validation-status constraint does not define a separate partial value.
        validation_status = "valid"
        chat_response = _restore_line_breaks(output.chat_response.strip())
        changes = output.state_updates.model_dump(exclude_unset=True, mode="python")
        changes_json = output.state_updates.model_dump(exclude_unset=True, mode="json")
        update_status = "no_changes"

        proposed_origin = changes.get("origin")
        if isinstance(proposed_origin, dict):
            label = proposed_origin["label"]
            current_origin = current_state.origin
            if (
                current_origin is not None
                and current_origin.label is not None
                and current_origin.label.casefold() == label.casefold()
            ):
                changes.pop("origin")
                changes_json.pop("origin", None)
            else:
                # An AI-proposed label cannot supply coordinates. Clear stale
                # coordinates when the traveler changes their origin label.
                changes["origin"] = PlanningOrigin(label=label)

        requested_destinations = changes.get("destination_ids")
        if requested_destinations is not None:
            allowed_destinations = retrieved_destination_ids | set(current_state.destination_ids)
            if not set(requested_destinations).issubset(allowed_destinations):
                changes.pop("destination_ids")
                changes_json.pop("destination_ids", None)
                update_status = "needs_clarification"
                chat_response = f"{chat_response}{UNMATCHED_DESTINATION_NOTE}"

        current_values = current_state.model_dump(mode="json")
        for field_name, value in list(changes_json.items()):
            if field_name in changes and current_values.get(field_name) == value:
                changes.pop(field_name)
                changes_json.pop(field_name)

        try:
            if changes:
                state_values = current_state.model_dump()
                if (
                    current_state.route_preferences is not None
                    and current_state.route_preferences.road_access_confirmed
                    and changes.keys() & {"origin", "destination_ids", "return_to_origin"}
                ):
                    state_values["route_preferences"] = None
                    changes_json["route_preferences"] = None
                if (
                    "destination_ids" in changes
                    and changes["destination_ids"] != current_state.destination_ids
                ):
                    # Choices and allowances belong to the old destinations.
                    state_values.update(
                        selected_transport_option_ids=[],
                        selected_activity_option_ids=[],
                        selected_accommodation_ids=[],
                        cost_allowances=[],
                        transport_pricing=[],
                        accommodation_pricing=[],
                        age_pricing_rules=[],
                    )
                base_for_merge = PlanningState.model_validate(state_values)
                next_state, reconciled_updates = _merge_and_reconcile_planning_state(
                    base_for_merge, changes,
                )
                for field_name, value in reconciled_updates.items():
                    if field_name not in changes:
                        changes_json[field_name] = json.loads(json.dumps(value, default=str))
                if update_status != "needs_clarification":
                    update_status = "applied"
            elif update_status != "needs_clarification":
                update_status = "no_changes"
        except ValidationError:
            next_state = current_state
            changes_json = {}
            update_status = "invalid_output"
            validation_status = "invalid"
            chat_response = fallback_response

    # Short answers ("Just me", "600", "Easy", "Tomorrow") are read here, beside the
    # question they answer, so a model failure never loses them. What the words clearly
    # say wins over what the model proposed.
    last_assistant = (
        data.history[-1].content
        if data.history and data.history[-1].role == "assistant"
        else None
    )
    answered = {
        field: value
        for field, value in interpret_short_answer(
            data.message, current_state, _local_today(), last_assistant=last_assistant,
        ).items()
        if getattr(next_state, field) != value
    }
    if answered:
        try:
            next_state, reconciled_answered = _merge_and_reconcile_planning_state(
                next_state, answered,
            )
            changes_json.update(json.loads(json.dumps(reconciled_answered, default=str)))
            update_status = "applied"
            if chat_response == fallback_response:
                # The model gave nothing usable, so say what was saved and ask the next
                # question the plan needs.
                chat_response = " ".join(filter(None, [
                    f"Got it: {describe(answered)}.",
                    compute_stage(next_state).next_question,
                ]))
        except ValidationError:
            pass  # an answer the plan cannot hold (for example 500 travelers) is not saved

    elif is_vague_date_answer(data.message, next_state, _local_today()):
        # "This month" names no day; the model's reply may treat it as settled.
        chat_response = DATE_NEEDED_REPLY

    if output is not None and (rejected_fields or unconfirmed_fields):
        # The model's own reply may claim something that was not saved, so it is
        # replaced by a plain note and the next real question.
        chat_response = _refusal_reply(
            rejected_fields,
            unconfirmed_fields,
            origin_label=(next_state.origin.label if next_state.origin else None),
            next_question=compute_stage(next_state).next_question,
        )

    # If the traveler clearly named one catalog destination and the model did not select
    # it (cautious models often just ask questions), add it here so the plan moves on.
    resolver_matches = (
        match_destinations(data.message, catalog)
        if catalog and not next_state.destination_ids
        else []
    )
    # A question about a place ("What time does Museo Panabo open?") is not a request
    # to add it.
    asking = _looks_like_question(data.message) or (
        output is not None
        and output.intent in {"question", "logistics", "smalltalk"}
        and not _PLAN_REQUEST_WORDS.search(data.message)
    )
    auto_added = (
        pick_single_destination(data.message, catalog)
        if resolver_matches and not current_state.destination_ids and not asking
        else None
    )
    if auto_added is not None:
        try:
            next_state = PlanningState.model_validate(
                {**next_state.model_dump(), "destination_ids": [auto_added.destination_id]},
            )
            changes_json["destination_ids"] = [auto_added.destination_id]
            update_status = "applied"
            cleaned_intro = strip_missing_catalog_claims(chat_response)
            chat_response = (
                f"{cleaned_intro}\n\nI added {auto_added.name} to your plan."
                if cleaned_intro
                else f"I added {auto_added.name} to your plan."
            )
            resolver_matches = []
        except ValidationError:
            auto_added = None

    # Stops are already picked and the traveler names another catalog place. An explicit
    # "add" puts it in the plan; anything else offers that one place as a card. Either
    # way the place they named is never swapped for a ranking of the whole category.
    named_card_ids: list[int] = []
    named_add_done = False
    output_intent_early = output.intent if output is not None else None

    if auto_added is None and catalog and not current_state.destination_ids and not asking:
        named_picks = pick_named_destinations(data.message, catalog)
        if not named_picks and (
            _AFFIRMATION_CONFIRM.fullmatch(data.message)
            or output_intent_early in {"plan_trip", "modify_trip"}
        ):
            for hist_msg in reversed(data.history[-4:]):
                if getattr(hist_msg, "role", None) != "user":
                    continue
                hist_picks = pick_named_destinations(hist_msg.content, catalog)
                if hist_picks:
                    named_picks = hist_picks
                    break
        if named_picks:
            picked_ids = [m.destination_id for m in named_picks]
            try:
                next_state = _state_with_destinations(next_state, picked_ids)
                changes_json["destination_ids"] = list(picked_ids)
                update_status = "applied"
                named_add_done = True
                confirm = await _add_confirmation(
                    session,
                    picked_ids,
                    newly_added_count=len(picked_ids),
                )
                next_q = compute_stage(next_state).next_question
                chat_response = f"{confirm} {next_q}" if next_q else confirm
                resolver_matches = []
            except ValidationError:
                named_card_ids = picked_ids[:MORE_WITH_PICKS]

    if catalog and current_state.destination_ids and not named_add_done:
        # What the traveler had before this message: the model's own proposals (which
        # can name the wrong place) do not count as picks.
        already_picked = set(current_state.destination_ids)
        unpicked = [(i, n) for i, n in catalog if i not in already_picked]
        named_matches = match_destinations(data.message, unpicked)
        named_picks = pick_named_destinations(data.message, unpicked)
        should_add_named = bool(named_picks) and (
            _asks_to_add(data.message)
            or (
                output_intent_early in {"plan_trip", "modify_trip"}
                and len(named_picks) >= 1
                and not asking
            )
        )
        if should_add_named:
            added_ids = [m.destination_id for m in named_picks]
            new_ids = [*current_state.destination_ids, *added_ids]
            try:
                next_state = _state_with_destinations(next_state, new_ids)
                changes_json["destination_ids"] = list(new_ids)
                update_status = "applied"
                named_add_done = True
                # The traveler named place(s): add them deterministically and write the
                # confirmation here so the text can never disagree with the plan.
                chat_response = await _add_confirmation(
                    session,
                    new_ids,
                    newly_added_count=len(added_ids),
                )
            except ValidationError:
                named_card_ids = added_ids[:MORE_WITH_PICKS]
        elif named_matches and output_intent_early not in {
            "question", "logistics", "smalltalk",
        }:
            # Offering a card is the model's call (a question stays a text answer);
            # an explicit "add" above does not depend on how the model labelled it.
            named_card_ids = [
                match.destination_id for match in named_matches[:MORE_WITH_PICKS]
            ]

    if (
        output is not None
        and stripped_benign
        and not changes_json
        and auto_added is None
        and not named_add_done
        and not rejected_fields
        and not unconfirmed_fields
        and _CLAIMS_A_CHANGE.search(chat_response)
    ):
        next_q = compute_stage(next_state).next_question
        note = (
            "I couldn't save that detail directly from chat, so your current "
            "plan is unchanged. Use the options below or state it directly."
        )
        chat_response = f"{note} {next_q}" if next_q else note

    # "Is there a place to go in Panabo?" asks for places. Whatever the model labelled
    # it, the traveler gets that town's places as cards (never when something was just
    # added or a specific place was named).
    town_card_ids: list[int] = []
    town_place = ""
    if (
        not named_add_done
        and not named_card_ids
        and requested_locations
        and output_intent_early != "show_places"
        and _looks_like_browse(data.message)
        # A whole place name typed ("Museo Panabo") is about that place, not the town.
        and not any(m.full for m in match_destinations(data.message, catalog or []))
    ):
        repo = AIItineraryRepository(session)
        for place in requested_locations:
            town_card_ids = await repo.list_active_destination_ids_in_place(
                place, limit=MAX_SUGGESTIONS,
            )
            if town_card_ids:
                town_place = place
                break

    # A town the traveler asked to browse becomes the plan's destination area (a place
    # merely mentioned does not; the model can record "I want to stay in X" itself).
    if (
        requested_locations
        and next_state.destination_area is None
        and town_card_ids
    ):
        area = requested_locations[0].strip().title()
        try:
            next_state = PlanningState.model_validate(
                {**next_state.model_dump(), "destination_area": area},
            )
            changes_json["destination_area"] = area
            update_status = "applied"
        except ValidationError:
            pass

    preview_started = perf_counter()
    preview = await PlanningService(session, route_service).preview(
        PlanningPreviewRequest(
            input_revision=data.input_revision,
            state=next_state,
        ),
    )
    _log_timing("planning_preview", preview_started)
    recommendations = []
    recommendation_total_candidates = 0
    recommendation_shortfall_reason = None
    output_intent = output.intent if output is not None else None
    output_place_query = output.place_query if output is not None else None
    origin_coord = (
        RouteCoordinate(
            label=next_state.origin.label,
            lat=next_state.origin.lat,
            lng=next_state.origin.lng,
        )
        if next_state.origin is not None
        and next_state.origin.lat is not None
        and next_state.origin.lng is not None
        else None
    )
    selected_modes = tuple(next_state.selected_transport_option_ids)
    travel_mode = {
        ("mode:personal_vehicle",): "driving",
        ("mode:walking",): "walking",
    }.get(selected_modes, "public_transport" if selected_modes else "driving")

    if named_add_done:
        # The traveler asked to add a named place and it was added: no cards, whatever
        # the model labelled the message, and earlier talk of other kinds must not
        # bring a ranking back.
        pass
    elif output_intent == "show_places":
        place_query = output_place_query or AIPlaceQuery()
        categories = list(place_query.categories) or (
            [retrieval_interest] if retrieval_interest else []
        )
        requested_province_raw = (place_query.province or "").strip() or None
        target_province: str | None = None
        outside_province: str | None = None
        if requested_province_raw is not None:
            target_province = canonical_province_name(requested_province_raw)
            if target_province is None:
                outside_province = requested_province_raw
        elif requested_locations:
            for loc in requested_locations:
                mapped = canonical_province_name(loc)
                if mapped is not None:
                    target_province = mapped
                    break

        if target_province is None and outside_province is None:
            wants_nearby_origin = bool(
                re.search(
                    r"\b(near\s+me|nearby|around\s+here|here|closest|in\s+my\s+city|in\s+town)\b",
                    data.message,
                    flags=re.IGNORECASE,
                )
            )
            if wants_nearby_origin:
                if origin_coord is not None:
                    target_province = province_for_destination(
                        origin_coord.lat,
                        origin_coord.lng,
                        district=origin_coord.label,
                    )
                elif next_state.origin is not None and next_state.origin.label:
                    target_province = canonical_province_name(next_state.origin.label)

        if outside_province is not None:
            nearby = nearest_provinces(
                lat=origin_coord.lat if origin_coord is not None else None,
                lng=origin_coord.lng if origin_coord is not None else None,
            )
            recommendation_shortfall_reason = (
                f"{outside_province} is outside the Davao Region (Region XI). "
                f"Closest Region XI provinces to explore: {', '.join(nearby[:3])}."
            )
            chat_response = recommendation_shortfall_reason
        else:
            ranking_started = perf_counter()
            place_result = await RecommendationService(session).rank_place_query(
                categories=categories,
                province=target_province,
                origin=origin_coord,
                travel_mode=travel_mode,
                total_budget=next_state.total_budget,
                budget_scope=next_state.budget_scope,
                traveler_count=next_state.traveler_count,
                adult_count=next_state.adult_count,
                child_ages=next_state.child_ages,
                day_count=next_state.day_count,
                limit=place_query.limit,
                osrm_client=route_service.osrm_client if route_service is not None else None,
            )
            _log_timing("recommendation_ranking", ranking_started)
            picked_now = set(next_state.destination_ids)
            recommendations = [
                planning_recommendation_from_top_place(item)
                for item in place_result.items
                if item.destination_id not in picked_now
            ][: (MORE_WITH_PICKS if picked_now else MAX_SUGGESTIONS)]
            recommendation_total_candidates = place_result.total_candidates
            recommendation_shortfall_reason = place_result.shortfall_reason
            if recommendation_shortfall_reason is not None and not recommendations:
                # With no cards there is nothing to introduce, so say why. With
                # some cards the model's reply stays and the reason is a note.
                chat_response = recommendation_shortfall_reason
    elif town_card_ids:
        recommendations = await _named_place_cards(
            session,
            town_card_ids,
            travel_mode=travel_mode,
            reason=f"In {town_place.title()}.",
        )
        recommendation_total_candidates = len(recommendations)
    elif output_intent in {"question", "logistics", "smalltalk"}:
        # Q&A, logistics, and small talk stay concise text replies without card dumps.
        # So does a named place that was just added: the traveler got what they asked
        # for, and an earlier interest in the chat must not bring other cards back.
        pass
    elif named_card_ids:
        recommendations = await _named_place_cards(
            session,
            named_card_ids,
            travel_mode=travel_mode,
            reason="Matches the place you named.",
        )
        recommendation_total_candidates = len(recommendations)
    else:
        # If the model did not record an interest the traveler stated, use the one the
        # catalog retrieval detected in the message so the Top 5 cards still appear.
        ranking_interests = list(next_state.interests) or (
            [retrieval_interest] if retrieval_interest else []
        )
        if not next_state.destination_ids and not ranking_interests:
            # Without interests there is nothing to rank. If the traveler named a place the
            # catalog matched, offer those places as selectable cards instead of leaving the
            # plan with no way to choose a destination.
            card_ids = [match.destination_id for match in resolver_matches] or (
                list(named_destination_ids or []) if requested_locations else []
            )
            if card_ids:
                recommendations = await _named_place_cards(
                    session,
                    list(dict.fromkeys(card_ids))[:MAX_SUGGESTIONS],
                    travel_mode=travel_mode,
                    reason=(
                        f"Matches the place you named: {', '.join(requested_locations)}"
                        if requested_locations
                        else "Matches the place you named."
                    ),
                    matched_fields=["location"],
                )
                recommendation_total_candidates = len(recommendations)
            if not recommendations:
                recommendation_shortfall_reason = (
                    "No travel interests were supplied, so there is no preference match to rank."
                )
        elif not next_state.destination_ids or retrieval_interest:
            # With stops already chosen, only rank when this message asked for more of an
            # interest, and never offer a place that is already in the plan.
            already_selected = set(next_state.destination_ids)
            if already_selected:
                ranking_interests = [retrieval_interest]
            ranking_started = perf_counter()
            top_places = await RecommendationService(session).rank_top_places(
                data=TopPlacesRequest(
                    interests=ranking_interests,
                    origin=origin_coord,
                    # Catalog fare choices mean the traveler is commuting; no choice
                    # yet is ranked by car.
                    travel_mode=travel_mode,
                    total_budget=next_state.total_budget,
                    budget_scope=next_state.budget_scope,
                    traveler_count=next_state.traveler_count,
                    adult_count=next_state.adult_count,
                    child_ages=next_state.child_ages,
                    day_count=next_state.day_count,
                    activity_level=next_state.activity_level,
                    travel_start_date=next_state.travel_start_date,
                    prefers_quiet=bool(next_state.prefers_quiet),
                    priority_order=list(next_state.priority_order),
                    fill_to_limit=True,
                ),
                osrm_client=route_service.osrm_client if route_service is not None else None,
            )
            _log_timing("recommendation_ranking", ranking_started)
            recommendations = [
                planning_recommendation_from_top_place(item)
                for item in top_places.items
                if item.destination_id not in already_selected
            ][: (MORE_WITH_PICKS if already_selected else MAX_SUGGESTIONS)]
            recommendation_total_candidates = top_places.total_candidates
            recommendation_shortfall_reason = top_places.shortfall_reason
            if already_selected:
                # The plan already has stops, so a thin result is not worth replacing the
                # model's reply with a shortfall message.
                recommendation_shortfall_reason = None
            if recommendation_shortfall_reason is not None and not recommendations:
                # Only when there are no cards: the catalog and route checks are
                # authoritative over model prose. With cards, the reason stays a note.
                chat_response = recommendation_shortfall_reason
    # The stage never moves past "picking" and only the model can label a message
    # "plan_trip", so a clear "plan it" got the same offer again. With picks and every
    # detail in hand, the go-ahead starts the trip: the app builds it on this intent.
    planning_now = (
        bool(next_state.destination_ids)
        and not compute_stage(next_state).missing_details
        and _is_go_ahead(data)
    )
    if planning_now:
        output_intent = "plan_trip"
        chat_response = PLAN_NOW_REPLY
        recommendations = []
    chat_response = align_text_with_cards(
        chat_response,
        cards=[(item.destination_id, item.name) for item in recommendations],
        allowed_ids=set(next_state.destination_ids)
        | {match.destination_id for match in (match_destinations(data.message, catalog or []))},
        catalog=catalog or [],
        origin_label=(next_state.origin.label if next_state.origin else None),
    )
    if support_text is not None:
        # No price, distance, travel time or opening hour the facts do not hold, and a
        # sentence about one place only uses that place's own records.
        by_place = dict(support_by_place or {})
        support_parts = [support_text, card_figures_text(recommendations)]
        general_parts = [general_text] if general_text else []
        for item in recommendations:
            by_place[item.destination_id] = (
                f"{by_place.get(item.destination_id, '')} {card_figures(item)}"
            )
        rec_ids = {item.destination_id for item in recommendations}
        matched_ids = {m.destination_id for m in match_destinations(data.message, catalog or [])}
        all_place_ids = set(next_state.destination_ids) | matched_ids | rec_ids
        if all_place_ids:
            dest_rows = await AIItineraryRepository(session).list_active_destinations_by_ids(
                list(all_place_ids),
            )
            haversine_fn = None
            if origin_coord is not None:
                from app.features.routes.snap_policy import haversine_meters

                haversine_fn = haversine_meters
            for dest in dest_rows:
                dest_support = _destination_support_text(
                    dest,
                    accommodations=preview.accommodation_options,
                    transportations=preview.transport_options,
                )
                if dest_support:
                    by_place[dest.destination_id] = (
                        f"{by_place.get(dest.destination_id, '')} {dest_support}".strip()
                    )
                    support_parts.append(dest_support)
                if (
                    haversine_fn is not None
                    and dest.destination_id not in rec_ids
                    and dest.lat is not None
                    and dest.lng is not None
                ):
                    dist_km = (
                        haversine_fn(
                            (origin_coord.lat, origin_coord.lng),
                            (float(dest.lat), float(dest.lng)),
                        )
                        / 1000.0
                    )
                    est_mins = max(1, round((dist_km / 35.0) * 60))
                    dist_text = f"{est_mins} minutes {round(dist_km, 1)} km"
                    by_place[dest.destination_id] = (
                        f"{by_place.get(dest.destination_id, '')} {dist_text}".strip()
                    )
                    support_parts.append(dist_text)
        preview_general, preview_by_place = _preview_support_fragments(preview)
        if preview_general:
            general_parts.append(preview_general)
            support_parts.append(preview_general)
        for dest_id, fragment in preview_by_place.items():
            by_place[dest_id] = f"{by_place.get(dest_id, '')} {fragment}".strip()
            support_parts.append(fragment)
        merged_general = " ".join(part for part in general_parts if part)
        merged_support = " ".join(part for part in support_parts if part)
        has_recommendation_cards = bool(recommendations)
        is_discovery_turn = has_recommendation_cards and output_intent not in {
            "question",
            "logistics",
        }
        chat_response, dropped_figures = ground_figures(
            chat_response,
            merged_support,
            general_text=merged_general,
            by_place=by_place,
            names=catalog or [],
            suppress_figure_note=is_discovery_turn,
        )
        # Statements about a place that its records do not hold (no figures involved).
        # In the default "log" mode this only records what it found.
        chat_response, dropped_claims = check_claims(
            chat_response,
            mode=get_settings().claims_check_mode,
            message=data.message,
            support_by_place=by_place,
            names=catalog or [],
            extra_support=merged_general,
            log=_log_claims,
        )
        if is_discovery_turn:
            chat_response = _polish_discovery_reply(
                chat_response,
                message=data.message,
                cards=[(item.destination_id, item.name) for item in recommendations],
            )
            chat_response = align_text_with_cards(
                chat_response,
                cards=[(item.destination_id, item.name) for item in recommendations],
                allowed_ids=set(next_state.destination_ids)
                | {match.destination_id for match in (match_destinations(data.message, catalog or []))},
                catalog=catalog or [],
                origin_label=(next_state.origin.label if next_state.origin else None),
            )
    chat_response = _sanitize_chat_response(chat_response) or (
        "I added those places to your plan. Want to add more or start planning?"
        if named_add_done
        else fallback_response
    )
    return (
        chat_response,
        AIPlanningChatResult(
            input_revision=data.input_revision,
            intent=output_intent,
            place_query=output_place_query,
            suggested_replies=(
                []
                if output is None or planning_now or _next_question_is_structured(next_state)
                else output.suggested_replies
            ),
            state_updates=changes_json,
            update_status=update_status,
            preview=preview,
            recommendations=recommendations,
            recommendation_total_candidates=recommendation_total_candidates,
            recommendation_shortfall_reason=recommendation_shortfall_reason,
            conversation=compute_stage(next_state).as_prompt_payload(),
        ),
        validation_status,
    )


def _parse_trip_draft(content: str) -> dict | None:
    """The draft JSON, with off-region or unusable stop coordinates cleared."""
    try:
        draft = json.loads(_strip_json_fence(content))
    except (TypeError, ValueError):
        return None
    if not isinstance(draft, dict) or not str(draft.get("reply") or "").strip():
        return None
    days = draft.get("days")
    if not isinstance(days, list):
        draft["days"] = []
        draft["should_create_itinerary"] = False
        return draft
    for day in days:
        activities = day.get("activities") if isinstance(day, dict) else None
        for activity in activities if isinstance(activities, list) else []:
            if not isinstance(activity, dict):
                continue
            lat, lng = activity.get("lat"), activity.get("lng")
            numeric = (
                isinstance(lat, (int, float)) and isinstance(lng, (int, float))
                and not isinstance(lat, bool) and not isinstance(lng, bool)
            )
            # The Region XI outline, not a rectangle: a box also covers parts
            # of Cotabato, Bukidnon and Caraga.
            inside = numeric and region_status(lat, lng) == "inside"
            if not inside:
                # The app places a stop without coordinates by name instead of
                # pinning it somewhere wrong (or in the sea).
                activity["lat"] = None
                activity["lng"] = None
    return draft


_FILLER_ACTIVITY_CATEGORIES = frozenset({
    "food", "meal", "restaurant", "dining", "cafe",
    "transit", "travel", "ferry", "boat",
    "stay", "hotel", "accommodation", "rest", "buffer", "depart", "return",
})
_FILLER_ACTIVITY_WORDS = re.compile(
    r"\b(?:breakfast|lunch|dinner|merienda|snack|coffee|ferry|barge|roro|pier|"
    r"wharf|port|check[- ]?in|check[- ]?out|drive|transfer|travel|return|depart|"
    r"arrival|arrive|rest)\b",
    re.IGNORECASE,
)


def _match_draft_destination(
    title: str,
    dest_id: Any,
    *,
    by_id: dict[int, Destination],
    by_lower: dict[str, Destination],
    catalog_pairs: list[tuple[int, str]],
) -> Destination | None:
    if isinstance(dest_id, int) and not isinstance(dest_id, bool) and dest_id in by_id:
        return by_id[dest_id]
    normalized = " ".join(title.split()).casefold()
    if normalized in by_lower:
        return by_lower[normalized]
    picked = pick_single_destination(title, catalog_pairs)
    if picked is not None and picked.destination_id in by_id:
        return by_id[picked.destination_id]
    matches = match_destinations(title, catalog_pairs)
    if matches and (matches[0].full or matches[0].strong):
        return by_id.get(matches[0].destination_id)
    return None


def _is_logistics_or_meal_activity(activity: dict) -> bool:
    category = str(activity.get("category") or "").strip().lower()
    title = str(activity.get("title") or "").strip()
    return category in _FILLER_ACTIVITY_CATEGORIES or bool(
        _FILLER_ACTIVITY_WORDS.search(title)
    )


def _has_geo_violation(
    days_with_stops: list[list[Destination]],
    *,
    max_same_day_jump_km: float = 140.0,
) -> bool:
    seen_islands: set[str] = set()
    current_island: str | None = None
    for stops in days_with_stops:
        for dest in stops:
            island = normalize_island_group(getattr(dest, "island_group", None))
            if island != current_island:
                if island in seen_islands:
                    return True
                seen_islands.add(island)
                current_island = island
        if len(days_with_stops) >= 2:
            for a, b in zip(stops, stops[1:]):
                if (
                    haversine_km(
                        PlannerPoint(float(a.lat), float(a.lng), None),
                        PlannerPoint(float(b.lat), float(b.lng), None),
                    )
                    > max_same_day_jump_km
                ):
                    return True
    return False


def _support_peso_text(value: Any) -> str | None:
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float, Decimal)):
        return f"₱{value}"
    text = str(value).strip()
    if not text:
        return None
    return f"₱{text}" if re.fullmatch(r"\d[\d,]*(?:\.\d+)?", text) else text


def _strip_grounding_notes(text: str) -> str:
    return (
        text.replace(NO_DATA_ANSWER, "")
        .replace(FIGURE_NOTE, "")
        .replace(CLAIM_NOTE, "")
        .strip()
    )


_GENERIC_TIP_SENTENCE_RX = re.compile(
    r"^\s*(?:a\s+)?tip:\s+.*$",
    re.IGNORECASE,
)
_ASKS_FOR_TIPS_RX = re.compile(
    r"\b(?:tip|tips|advice|bring|pack|wear|crowd|when should|best time)\b",
    re.IGNORECASE,
)


def _polish_discovery_reply(
    reply: str,
    *,
    message: str,
    cards: list[tuple[int, str]],
) -> str:
    """Keep discovery carousel replies free of generic tips and figure disclaimers."""
    text = _strip_grounding_notes(reply)
    if not _ASKS_FOR_TIPS_RX.search(message or ""):
        stripped, _ = filter_sentences(
            text,
            lambda sentence: bool(_GENERIC_TIP_SENTENCE_RX.match(sentence.strip())),
        )
        text = stripped.strip()
    sentences = [s for line in text.split("\n") for s in _SENTENCE_END.split(line) if s.strip()]
    only_questions = bool(sentences) and all(s.rstrip().endswith("?") for s in sentences)
    if not text or only_questions:
        names = [name.strip() for _, name in cards if name.strip()]
        if names:
            shown = (
                ", ".join(names[:-1]) + f" and {names[-1]}"
                if len(names) > 1
                else names[0]
            )
            lead = (
                f"Here is {shown} from our catalog — tap + Add on the card below to include it in your plan."
                if len(names) == 1
                else f"Here are {len(names)} places from our catalog: {shown}."
            )
            return f"{lead} {text}".strip() if only_questions else lead
    return text


def _destination_support_text(
    dest: Any,
    *,
    accommodations: list[Any] | None = None,
    transportations: list[Any] | None = None,
) -> str:
    """Build full grounding support text for one catalog destination and linked options."""
    dest_id = getattr(dest, "destination_id", None)
    cost = getattr(dest, "estimated_cost", None)
    cost_text = f"₱{cost}" if isinstance(cost, (int, float, Decimal)) and cost > 0 else None
    raw_hours = getattr(dest, "operating_hours", None)
    hours_text = raw_hours or ("Open 24 hours" if getattr(dest, "open_24_hours", False) else None)
    parts: list[str] = [
        str(v)
        for v in (
            getattr(dest, "name", None),
            getattr(dest, "category", None),
            getattr(dest, "location", None),
            getattr(dest, "district", None),
            hours_text,
            _support_peso_text(getattr(dest, "entrance_fee", None)),
            _support_peso_text(getattr(dest, "overnight_fee", None)),
            cost_text,
            getattr(dest, "how_to_get_there", None),
            getattr(dest, "estimated_travel_time", None),
            getattr(dest, "travel_notes", None),
            getattr(dest, "description", None),
        )
        if v is not None and str(v).strip()
    ]
    for acc in accommodations or ():
        if dest_id is None or getattr(acc, "destination_id", None) != dest_id:
            continue
        raw_price = getattr(acc, "price", None)
        if raw_price is None:
            raw_price = getattr(acc, "listed_price", None)
        parts.extend(
            str(v)
            for v in (
                getattr(acc, "name", None),
                getattr(acc, "room_type", None),
                _support_peso_text(raw_price),
                getattr(acc, "charging_unit", None) or getattr(acc, "price_basis", None),
            )
            if v is not None and str(v).strip()
        )
    for tr in transportations or ():
        if dest_id is None or getattr(tr, "destination_id", None) != dest_id:
            continue
        raw_price = getattr(tr, "price", None)
        if raw_price is None:
            raw_price = getattr(tr, "listed_price", None)
        dur_mins = getattr(tr, "duration_minutes", None)
        parts.extend(
            str(v)
            for v in (
                getattr(tr, "vehicle_type", None),
                getattr(tr, "transport_mode", None),
                getattr(tr, "route_from", None),
                getattr(tr, "route_to", None),
                _support_peso_text(raw_price),
                f"{dur_mins} minutes" if dur_mins is not None else None,
                getattr(tr, "duration_text", None),
            )
            if v is not None and str(v).strip()
        )
    return " ".join(parts)


def _preview_support_fragments(preview: Any) -> tuple[str, dict[int, str]]:
    """Extract verified budget and route/OSRM figures computed by PlanningService."""
    general_parts: list[str] = []
    by_place: dict[int, list[str]] = {}

    budget = getattr(preview, "budget", None)
    for val in (
        getattr(preview, "whole_trip_budget", None),
        getattr(budget, "priced_subtotal", None),
        getattr(budget, "total_estimate", None),
        getattr(budget, "remaining_budget", None),
        getattr(budget, "suggested_trip_funds", None),
        getattr(budget, "over_budget_amount", None),
        getattr(budget, "reserve_amount", None),
    ):
        peso = _support_peso_text(val)
        if peso:
            general_parts.append(peso)
    for line in getattr(budget, "lines", None) or ():
        for val in (getattr(line, "amount", None), getattr(line, "unit_amount", None)):
            peso = _support_peso_text(val)
            if peso:
                general_parts.append(peso)

    route = getattr(preview, "route", None)
    summary = getattr(route, "summary", None)
    if summary is not None:
        if summary.total_distance_km is not None:
            general_parts.append(f"{summary.total_distance_km} km")
        if summary.total_duration_minutes is not None:
            general_parts.append(f"{summary.total_duration_minutes} minutes")
        for leg in getattr(summary, "legs", None) or ():
            leg_text = f"{leg.distance_km} km {leg.duration_minutes} minutes"
            general_parts.append(leg_text)
            for did in (leg.from_destination_id, leg.to_destination_id):
                if isinstance(did, int):
                    by_place.setdefault(did, []).append(leg_text)
            for crossing in getattr(leg, "sea_crossings", None) or ():
                c_parts = [
                    f"{crossing.distance_km} km",
                    f"{crossing.crossing_minutes} minutes",
                    f"{crossing.typical_wait_minutes} minutes",
                    _support_peso_text(crossing.fare_passenger),
                    _support_peso_text(crossing.fare_vehicle),
                ]
                c_text = " ".join(p for p in c_parts if p)
                general_parts.append(c_text)
                for did in (leg.from_destination_id, leg.to_destination_id):
                    if isinstance(did, int):
                        by_place.setdefault(did, []).append(c_text)
        for crossing in getattr(summary, "sea_crossings", None) or ():
            c_parts = [
                f"{crossing.distance_km} km",
                f"{crossing.crossing_minutes} minutes",
                f"{crossing.typical_wait_minutes} minutes",
                _support_peso_text(crossing.fare_passenger),
                _support_peso_text(crossing.fare_vehicle),
            ]
            c_text = " ".join(p for p in c_parts if p)
            general_parts.append(c_text)

    fuel = getattr(preview, "fuel", None)
    if fuel is not None:
        for val in (
            f"{fuel.distance_km} km" if getattr(fuel, "distance_km", None) is not None else None,
            _support_peso_text(getattr(fuel, "amount", None)),
        ):
            if val:
                general_parts.append(val)

    return (
        " ".join(general_parts),
        {did: " ".join(parts) for did, parts in by_place.items()},
    )


def _ground_trip_draft(
    draft: dict,
    destinations: list[Destination],
    *,
    network=None,
    request_text: str = "",
    accommodations: list[Any] | None = None,
    transportations: list[Any] | None = None,
) -> dict:
    """Resolve trip-draft stops to catalog rows, drop ungrounded attractions, and cluster days."""
    raw_days = draft.get("days")
    if not destinations or not isinstance(raw_days, list):
        return draft

    by_id = {dest.destination_id: dest for dest in destinations}
    by_lower = {" ".join(dest.name.split()).casefold(): dest for dest in destinations}
    catalog_pairs = [(dest.destination_id, dest.name) for dest in destinations]

    day_entries: list[tuple[dict, list[tuple[dict, Destination | None]]]] = []
    any_grounded = False
    for day in raw_days:
        if not isinstance(day, dict):
            continue
        raw_acts = day.get("activities")
        if not isinstance(raw_acts, list):
            continue
        kept: list[tuple[dict, Destination | None]] = []
        for activity in raw_acts:
            if not isinstance(activity, dict):
                continue
            title = str(activity.get("title") or "").strip()
            if not title:
                continue
            dest = _match_draft_destination(
                title,
                activity.get("destination_id"),
                by_id=by_id,
                by_lower=by_lower,
                catalog_pairs=catalog_pairs,
            )
            if dest is not None:
                any_grounded = True
                enriched = {
                    **activity,
                    "destination_id": dest.destination_id,
                    "lat": float(dest.lat),
                    "lng": float(dest.lng),
                    "island_group": getattr(dest, "island_group", None),
                    "district": dest.district,
                }
                kept.append((enriched, dest))
            elif _is_logistics_or_meal_activity(activity):
                kept.append((dict(activity), None))
        if kept:
            day_entries.append((dict(day), kept))

    if draft.get("should_create_itinerary") is True and not any_grounded:
        return {**draft, "should_create_itinerary": False, "days": []}
    if not any_grounded:
        return draft

    # Fill coordinates on meal/transit items from nearest grounded stop in that day.
    first_grounded = next(
        dest for _, acts in day_entries for _, dest in acts if dest is not None
    )
    cleaned_days: list[dict] = []
    days_dests: list[list[Destination]] = []
    for day_meta, acts in day_entries:
        day_anchor = next((d for _, d in acts if d is not None), first_grounded)
        cur_anchor = day_anchor
        day_acts: list[dict] = []
        day_dest_list: list[Destination] = []
        for act, dest in acts:
            if dest is not None:
                cur_anchor = dest
                if not day_dest_list or day_dest_list[-1].destination_id != dest.destination_id:
                    day_dest_list.append(dest)
                day_acts.append(act)
            else:
                # Always anchor meal/transit stops to the nearest verified catalog stop
                # instead of keeping potentially fabricated LLM coordinates.
                act = {
                    **act,
                    "lat": float(cur_anchor.lat),
                    "lng": float(cur_anchor.lng),
                    "island_group": getattr(cur_anchor, "island_group", None),
                    "district": getattr(cur_anchor, "district", None),
                }
                day_acts.append(act)
        cleaned_days.append({
            **day_meta,
            "day": len(cleaned_days) + 1,
            "activities": day_acts,
        })
        days_dests.append(day_dest_list)

    # Re-cluster grounded stops if days ping-pong across islands or make impossible same-day jumps.
    unique_dests: dict[int, Destination] = {}
    act_by_dest_id: dict[int, list[dict]] = {}
    filler_by_anchor_id: dict[int, list[dict]] = {}
    for day in cleaned_days:
        last_did_in_day = next(
            (a["destination_id"] for a in day["activities"] if isinstance(a.get("destination_id"), int)),
            first_grounded.destination_id,
        )
        for act in day["activities"]:
            did = act.get("destination_id")
            if isinstance(did, int) and did in by_id:
                unique_dests[did] = by_id[did]
                act_by_dest_id.setdefault(did, []).append(act)
                last_did_in_day = did
            else:
                filler_by_anchor_id.setdefault(last_did_in_day, []).append(act)

    if len(cleaned_days) >= 2 and len(unique_dests) >= 2 and _has_geo_violation(days_dests):
        plan = plan_multi_day_route(
            stops=[
                StopPlanInput(
                    destination_id=d.destination_id,
                    name=d.name,
                    lat=float(d.lat),
                    lng=float(d.lng),
                    island_group=getattr(d, "island_group", None),
                    stay_duration_type=getattr(d, "stay_duration_type", None) or "half_day",
                    must_visit=True,
                )
                for d in unique_dests.values()
            ],
            days=len(cleaned_days),
            pace="balanced",
            driving=True,
            network=network,
        )
        rebuilt_days: list[dict] = []
        for planned_day in plan.days:
            if not planned_day.stops:
                continue
            acts_for_day: list[dict] = []
            for stop in planned_day.stops:
                if stop.destination_id is not None:
                    acts_for_day.extend(act_by_dest_id.get(stop.destination_id, []))
                    acts_for_day.extend(filler_by_anchor_id.get(stop.destination_id, []))
            if not acts_for_day:
                continue
            lead_names = ", ".join(s.name for s in planned_day.stops[:2])
            rebuilt_days.append({
                "day": len(rebuilt_days) + 1,
                "title": f"Day {len(rebuilt_days) + 1} • {lead_names}",
                "summary": f"Explore {lead_names} without backtracking.",
                "activities": acts_for_day,
            })
        if rebuilt_days:
            cleaned_days = rebuilt_days

    grounded_coords = [
        (act["lat"], act["lng"])
        for day in cleaned_days
        for act in day["activities"]
        if isinstance(act.get("destination_id"), int)
        and isinstance(act.get("lat"), (int, float))
        and isinstance(act.get("lng"), (int, float))
    ]
    updated = {**draft, "days": cleaned_days}
    if cleaned_days:
        updated["days_count"] = len(cleaned_days)
    if grounded_coords:
        updated["center_lat"] = round(
            sum(lat for lat, _ in grounded_coords) / len(grounded_coords), 5
        )
        updated["center_lng"] = round(
            sum(lng for _, lng in grounded_coords) / len(grounded_coords), 5
        )

    # Scrub unsupported figures and claims in draft reply and activity descriptions.
    dest_support_by_place = {
        d.destination_id: _destination_support_text(
            d, accommodations=accommodations, transportations=transportations,
        )
        for d in destinations
    }
    name_by_id = {d.destination_id: d.name for d in destinations}
    dest_support_text = " ".join([request_text, *dest_support_by_place.values()]).strip()
    if isinstance(updated.get("reply"), str) and updated["reply"].strip():
        scrubbed_reply, _ = ground_figures(
            updated["reply"],
            dest_support_text,
            general_text=request_text,
            by_place=dest_support_by_place,
            names=catalog_pairs,
        )
        scrubbed_reply, _ = check_claims(
            scrubbed_reply,
            mode="enforce",
            message=request_text,
            support_by_place=dest_support_by_place,
            names=catalog_pairs,
            extra_support=request_text,
        )
        updated["reply"] = (
            _strip_grounding_notes(scrubbed_reply)
            or "Here is your Davao Region trip plan built from Lakbay's verified catalog."
        )
    for day in updated.get("days") or []:
        for act in day.get("activities") or []:
            desc = act.get("description")
            if isinstance(desc, str) and desc.strip():
                dest_id = act.get("destination_id")
                scoped_support = (
                    f"{request_text} {dest_support_by_place[dest_id]}".strip()
                    if isinstance(dest_id, int) and dest_id in dest_support_by_place
                    else dest_support_text
                )
                focus_msg = name_by_id.get(dest_id, request_text) if isinstance(dest_id, int) else request_text
                cleaned, _ = ground_figures(
                    desc,
                    scoped_support,
                    general_text=request_text,
                    by_place=dest_support_by_place,
                    names=catalog_pairs,
                )
                cleaned, _ = check_claims(
                    cleaned,
                    mode="enforce",
                    message=focus_msg,
                    support_by_place=dest_support_by_place,
                    names=catalog_pairs,
                    extra_support=request_text,
                )
                cleaned = _strip_grounding_notes(cleaned)
                act["description"] = cleaned or str(act.get("title") or "")
    return updated


def _scrub_itinerary_options(
    *,
    options: list[AIItineraryOption],
    destinations: list[Destination],
    request_text: str = "",
    accommodations: list[Any] | None = None,
    transportations: list[Any] | None = None,
) -> list[AIItineraryOption]:
    """Scrub free-text itinerary fields against catalog facts so tips/notes cannot hallucinate."""
    names = [(d.destination_id, d.name) for d in destinations]
    name_by_id = {d.destination_id: d.name for d in destinations}
    support_by_place = {
        d.destination_id: _destination_support_text(
            d, accommodations=accommodations, transportations=transportations,
        )
        for d in destinations
    }
    support_text = " ".join([request_text, *support_by_place.values()])

    def _clean(text: str | None, *, destination_id: int | None = None) -> str | None:
        if not text or not text.strip():
            return text
        if destination_id is not None and destination_id in support_by_place:
            scoped_support = f"{request_text} {support_by_place[destination_id]}"
            focus_msg = name_by_id[destination_id]
        else:
            scoped_support = support_text
            focus_msg = request_text
        cleaned, _ = ground_figures(
            text,
            scoped_support,
            general_text=request_text,
            by_place=support_by_place,
            names=names,
        )
        cleaned, _ = check_claims(
            cleaned,
            mode="enforce",
            message=focus_msg,
            support_by_place=support_by_place,
            names=names,
            extra_support=request_text,
        )
        cleaned = _strip_grounding_notes(cleaned)
        return cleaned or None

    cleaned_options: list[AIItineraryOption] = []
    for opt in options:
        new_days = []
        for day in opt.days:
            new_acts = [
                act.model_copy(
                    update={
                        "description": _clean(act.description, destination_id=act.destination_id)
                        or act.title,
                        "why_this_fits": _clean(
                            act.why_this_fits, destination_id=act.destination_id
                        ),
                        "local_tip": _clean(act.local_tip, destination_id=act.destination_id),
                        "notes": _clean(act.notes, destination_id=act.destination_id),
                    }
                )
                for act in day.activities
            ]
            new_days.append(day.model_copy(update={"activities": new_acts}))
        cleaned_options.append(opt.model_copy(update={"days": new_days}))
    return cleaned_options


_QUESTION_START = re.compile(
    r"^\s*(what|when|where|which|who|whom|whose|why|how|is|are|was|were|does|do|did|"
    r"can|could|will|would|should|may|might|unsa|asa|kanus-a|kanusa|pila|ngano|ano|"
    r"saan|kailan|magkano|paano|sino|bakit)\b",
    re.IGNORECASE,
)


def _looks_like_question(message: str) -> bool:
    text = message.strip()
    return text.endswith("?") or _QUESTION_START.match(text) is not None


_CHAT_RESPONSE_FIELD = re.compile(
    r'"chat_*response"\s*:\s*"((?:[^"\\]|\\.)*)"', re.DOTALL,
)


DATE_NEEDED_REPLY = (
    "I need an exact day to plan around. Which date will you leave? "
    "For example, Dec 5, or this Friday."
)


def _local_today() -> date:
    """Today's date where the traveler is (the server's timezone, Asia/Manila)."""
    return datetime.now(ZoneInfo(get_settings().timezone)).date()


def _support_text(data: AIChatRequest, retrieved_context: list[dict]) -> str:
    """Everything a reply may quote figures from: the catalog records it was given, the
    traveler's own words and the numbers in their plan."""
    return f"{facts_text(retrieved_context)} {_general_text(data)}"


def _general_text(data: AIChatRequest) -> str:
    """The traveler's own words and plan numbers: allowed beside any place."""
    parts = [data.message]
    parts.extend(item.content for item in data.history if item.role == "user")
    state = data.planning_state
    if state is not None:
        parts.extend(
            str(value) for value in (
                state.total_budget, state.reserve_amount, state.traveler_count,
                state.day_count, state.night_count,
            ) if value is not None
        )
    return " ".join(parts)


_BROWSE_PATTERNS = (
    re.compile(
        r"\b(places?|spots?|attractions?|things?|something)\b.{0,25}"
        r"\b(to go|to visit|to see|to do|worth)\b",
        re.IGNORECASE,
    ),
    re.compile(r"\bwhat('?s| is| are)?\b.{0,30}\b(to do|to see|to visit)\b", re.IGNORECASE),
    re.compile(r"\bwhere (can|should|to)\b.{0,12}\bgo\b", re.IGNORECASE),
    re.compile(r"\bwhat\b.{0,12}\b(can|should|could)\b.{0,8}\b(do|see|visit)\b", re.IGNORECASE),
    re.compile(r"\b(any|got|have)\b.{0,20}\b(places?|spots?|attractions?)\b", re.IGNORECASE),
    re.compile(
        r"\b(unsa|asa|saan)\b.{0,20}\b(nindot|maganda|pasyalan|bisitahon)\b",
        re.IGNORECASE,
    ),
)


def _looks_like_browse(message: str) -> bool:
    """A request to be shown places (not a question about one named place)."""
    return any(pattern.search(message) for pattern in _BROWSE_PATTERNS)


_PICKED_PLAN_COMMAND_RX = re.compile(
    r"\b(?:plan\s+(?:a\s+trip|my\s+trip|with\s+my)|build\s+(?:my\s+)?(?:itinerary|route|plan)|"
    r"go\s+ahead|start\s+planning|use\s+(?:my|these)\s+picks?|continue|proceed)\b",
    re.IGNORECASE,
)
_INFO_QUERY_RX = re.compile(
    r"\b(?:how\s+much|entrance|fee|price|rate|cost|hours?|open|closing|where\s+is|"
    r"how\s+to\s+get|tell\s+me\s+about|details?\s+(?:for|about|of))\b",
    re.IGNORECASE,
)


def _format_peso(raw: object) -> str | None:
    try:
        amount = Decimal(str(raw).replace(",", "").strip())
    except Exception:
        return None
    if amount == amount.to_integral_value():
        return f"₱{int(amount):,}"
    return f"₱{amount:,.2f}".rstrip("0").rstrip(".")


def _dedupe_location_parts(location: object, district: object) -> str | None:
    parts: list[str] = []
    for raw in (location, district):
        if not isinstance(raw, str):
            continue
        text = raw.strip()
        if not text:
            continue
        text_l = text.lower()
        if any(text_l in existing.lower() for existing in parts):
            continue
        parts.append(text)
    return ", ".join(parts) if parts else None


def _message_mentions_rag_match(
    message: str,
    rag_matches: list[Any],
    picked_ids: set[int],
) -> bool:
    msg_words = " ".join(re.findall(r"[a-z0-9]+", message.lower()))
    if not msg_words:
        return False
    for match in rag_matches:
        payload = getattr(match, "payload", None) or {}
        if getattr(match, "source", "") == "destination" and getattr(match, "source_id", None) in picked_ids:
            return True
        if isinstance(dest_id := payload.get("destination_id"), int) and dest_id in picked_ids:
            return True
        for candidate in (payload.get("name"), payload.get("destination_name"), getattr(match, "title", "")):
            if not isinstance(candidate, str):
                continue
            cand_words = " ".join(re.findall(r"[a-z0-9]+", candidate.lower()))
            if len(cand_words) >= 4 and cand_words in msg_words:
                return True
    return False


def _format_picked_names(names: list[str]) -> str:
    if not names:
        return "your picks"
    if len(names) == 1:
        return names[0]
    if len(names) == 2:
        return f"{names[0]} and {names[1]}"
    return ", ".join(names[:-1]) + f", and {names[-1]}"


def _format_rag_rescue_reply(rag_matches: list[Any]) -> str | None:
    """Format verified catalog records from RAG matches when all live LLMs hit 429."""
    lines: list[str] = []
    for match in rag_matches[:3]:
        payload = getattr(match, "payload", None)
        if not isinstance(payload, dict) or not payload:
            continue
        source = getattr(match, "source", "")
        title = str(payload.get("name") or getattr(match, "title", "") or "").strip()
        if not title:
            continue
        if source == "destination":
            details: list[str] = []
            if loc := _dedupe_location_parts(payload.get("location"), payload.get("district")):
                details.append(loc)
            if isinstance(cat := payload.get("category"), str) and cat.strip():
                details.append(cat.strip())
            if isinstance(hours := payload.get("operating_hours"), str) and hours.strip():
                details.append(f"Hours: {hours.strip()}")
            if isinstance(fee := payload.get("entrance_fee"), str) and fee.strip():
                details.append(f"Entrance: {fee.strip()}")
            elif (cost := _format_peso(payload.get("estimated_cost"))) is not None:
                details.append(f"Est. cost: {cost}")
            lines.append(f"- {title}" + (f" ({' · '.join(details)})" if details else ""))
        elif source == "accommodation":
            dest = str(payload.get("destination_name") or "").strip()
            parts = [
                str(p).strip()
                for p in (payload.get("room_type"),)
                if isinstance(p, str) and p.strip()
            ]
            if (price := _format_peso(payload.get("price"))) is not None:
                parts.append(price)
            suffix = f" at {dest}" if dest and dest.lower() not in title.lower() else ""
            lines.append(f"- {title}{suffix}" + (f" ({' · '.join(parts)})" if parts else ""))
        elif source == "transportation":
            dest = str(payload.get("destination_name") or "").strip()
            parts: list[str] = []
            if (price := _format_peso(payload.get("price"))) is not None:
                parts.append(price)
            if isinstance(dur := payload.get("duration_text"), str) and dur.strip():
                parts.append(dur.strip())
            suffix = f" for {dest}" if dest and dest.lower() not in title.lower() else ""
            lines.append(f"- {title}{suffix}" + (f" ({' · '.join(parts)})" if parts else ""))
    if not lines:
        return None
    return "Here is what Lakbay's Davao guide has for that:\n" + "\n".join(lines)


_CLAIMS_A_CHANGE = re.compile(
    r"\b(i(?:'ve|\s+have)?\s+(?:added|set|updated|saved|changed|chose|selected|booked|removed)"
    r"|(?:added|updated|saved|booked|removed)\s+(?:the|your|it|that|them|those)\b"
    r"|(?:has|have)\s+been\s+(?:added|updated|saved|booked|removed))",
    re.IGNORECASE,
)


CALLER_OWNED_SELECTION_FIELDS = frozenset({
    "selected_transport_option_ids",
    "selected_activity_option_ids",
    "selected_accommodation_ids",
    "cost_allowances",
    "transport_pricing",
    "accommodation_pricing",
    "age_pricing_rules",
    "route_preferences",
    "fuel_assumptions",
})


def _is_caller_owned_selection_field(field_name: str) -> bool:
    return field_name in CALLER_OWNED_SELECTION_FIELDS or field_name.startswith("selected_")


CHAT_JSON_RETRY_NUDGE = (
    "Your previous reply was not valid planning JSON or could not be used. "
    "Return ONLY one valid JSON object with keys `chat_response`, `state_updates`, "
    "`intent`, and `suggested_replies` (no markdown fences, no extra prose). "
    "Only include explicitly stated changes in `state_updates`, and never include "
    "selected_* or route_preferences fields."
)


def build_chat_json_retry_nudge_messages(
    messages: list[dict[str, str]],
) -> list[dict[str, str]]:
    return [
        *messages,
        {"role": "user", "content": CHAT_JSON_RETRY_NUDGE},
    ]


def _build_recovery_reply(
    state: PlanningState,
    *,
    caller_selection_rejected: bool = False,
) -> str:
    next_q = compute_stage(state).next_question
    if caller_selection_rejected:
        base = (
            "I can't change your selected transport, accommodation, or route options "
            "from chat — your current preview is unchanged. Use the preview controls "
            "below to adjust those, or tell me what else to update."
        )
    else:
        base = (
            "I couldn't safely update your plan from that response, so your saved "
            "details are unchanged. Try stating one detail directly (for example: "
            "'3 travelers', '2 days, 1 night', or 'budget 5000') or use the "
            "preview controls."
        )
    return f"{base} {next_q}" if next_q else base


def _merge_and_reconcile_planning_state(
    base_state: PlanningState,
    updates: dict[str, Any],
) -> tuple[PlanningState, dict[str, Any]]:
    """Apply updates and reconcile cross-field PlanningState invariants before validation."""
    merged = base_state.model_dump()
    merged.update(updates)
    reconciled_updates = dict(updates)

    # Days vs nights: keep night_count <= day_count.
    if (
        "day_count" in updates
        and "night_count" not in updates
        and merged.get("day_count") is not None
        and merged.get("night_count") is not None
        and merged["night_count"] > merged["day_count"]
    ):
        reconciled_nights = max(0, merged["day_count"] - 1)
        merged["night_count"] = reconciled_nights
        reconciled_updates["night_count"] = reconciled_nights
    elif (
        "night_count" in updates
        and "day_count" not in updates
        and merged.get("night_count") is not None
        and merged.get("day_count") is not None
        and merged["night_count"] > merged["day_count"]
    ):
        reconciled_days = min(30, merged["night_count"] + 1)
        merged["day_count"] = reconciled_days
        reconciled_updates["day_count"] = reconciled_days

    # Travelers vs adults / child_ages / age_pricing_rules.
    if (
        "traveler_count" in updates
        and "adult_count" not in updates
        and "child_ages" not in updates
    ):
        new_total = merged.get("traveler_count")
        child_ages = list(merged.get("child_ages") or [])
        child_count = len(child_ages)
        if merged.get("adult_count") is not None or child_count > 0:
            if new_total is not None and child_count > 0 and new_total > child_count:
                new_adults = new_total - child_count
                merged["adult_count"] = new_adults
                reconciled_updates["adult_count"] = new_adults
            else:
                if merged.get("adult_count") is not None:
                    merged["adult_count"] = None
                    reconciled_updates["adult_count"] = None
                if child_ages:
                    merged["child_ages"] = []
                    reconciled_updates["child_ages"] = []
                if merged.get("age_pricing_rules"):
                    merged["age_pricing_rules"] = []
                    reconciled_updates["age_pricing_rules"] = []
    elif "adult_count" in updates or "child_ages" in updates:
        child_ages = list(merged.get("child_ages") or [])
        if "child_ages" in updates and child_ages and merged.get("adult_count") is None:
            total = merged.get("traveler_count")
            if total is not None and total >= len(child_ages):
                merged["adult_count"] = total - len(child_ages)
                reconciled_updates["adult_count"] = merged["adult_count"]
        if merged.get("adult_count") is not None and "traveler_count" not in updates:
            new_total = merged["adult_count"] + len(child_ages)
            if new_total >= 1 and merged.get("traveler_count") != new_total:
                merged["traveler_count"] = new_total
                reconciled_updates["traveler_count"] = new_total
        if not child_ages and merged.get("age_pricing_rules"):
            merged["age_pricing_rules"] = []
            reconciled_updates["age_pricing_rules"] = []

    validated = PlanningState.model_validate(merged)
    return validated, reconciled_updates


def _salvage_reply(content: str) -> str | None:
    """The traveler-facing text from a model reply that is not valid planning JSON.

    Broken or cut-off JSON still holds a "chat_response" string; a plain-text reply
    is the answer itself. Anything else (empty, a bare JSON object, code) gives None
    and the caller keeps the generic fallback.
    """
    text = (content or "").strip()
    if not text:
        return None
    candidate: str | None = None
    try:
        loaded = json.loads(_strip_json_fence(text))
    except (TypeError, ValueError):
        loaded = None
    if isinstance(loaded, dict):
        if "chat_response" in loaded:
            updates = loaded.get("state_updates")
            if isinstance(updates, dict) and any(
                _is_caller_owned_selection_field(str(k)) for k in updates
            ):
                return None
            value = loaded.get("chat_response")
            candidate = value.strip() if isinstance(value, str) else None
        else:
            # A misspelt key such as "chat__response": the text is still the answer.
            key = next((k for k in loaded if re.fullmatch(r"chat_*response", str(k))), None)
            value = loaded.get(key) if key else None
            candidate = value.strip() if isinstance(value, str) else None
    elif loaded is not None:
        return None
    else:
        field = _CHAT_RESPONSE_FIELD.search(text)
        if field is not None:
            try:
                candidate = json.loads(f'"{field.group(1)}"').strip()
            except ValueError:
                return None
        elif text[0] not in "{[`" and '"state_updates"' not in text and len(text) <= 1500:
            candidate = text
    if not candidate or len(candidate) > 2000:
        return None
    # Nothing was saved, so never show text that says something was.
    if _CLAIMS_A_CHANGE.search(candidate):
        return None
    return _restore_line_breaks(candidate)


def _restore_line_breaks(text: str) -> str:
    """Some models double-escape line breaks, so travelers would see a literal "\n"."""
    return text.replace("\\n", "\n")


def _strip_json_fence(content: str) -> str:
    value = content.strip()
    if value.startswith("```") and value.endswith("```"):
        value = value.split("\n", 1)[-1].rsplit("```", 1)[0].strip()
    elif "```" in value:
        fenced = re.search(r"```(?:json)?\s*(\{.*?\})\s*```", value, flags=re.DOTALL)
        if fenced:
            return fenced.group(1).strip()
    if not value.startswith("{") and "{" in value and "}" in value:
        start = value.find("{")
        end = value.rfind("}")
        if end > start:
            candidate = value[start : end + 1].strip()
            if '"chat_response"' in candidate:
                return candidate
    return value


def _parse_planning_chat_output_detailed(
    content: str,
) -> tuple[AIPlanningChatOutput | None, list[str], bool, dict[str, Any]]:
    """Parse planning chat JSON, separating caller-owned selection rejections from benign fields."""
    cleaned = _strip_json_fence(content)
    try:
        return AIPlanningChatOutput.model_validate_json(cleaned), [], False, {}
    except ValidationError:
        pass

    repaired_from_truncation = False
    try:
        raw = json.loads(cleaned)
    except (TypeError, ValueError):
        raw = None
        if "{" in cleaned:
            raw = _repair_truncated_json(cleaned[cleaned.find("{"):])
            repaired_from_truncation = raw is not None
        if raw is None:
            return None, [], False, {}

    required = {"chat_response"}
    optional = {"state_updates", "intent", "suggested_replies", "place_query"}
    if not isinstance(raw, dict) or not required <= set(raw):
        return None, [], False, {}
    if set(raw) - (required | optional):
        # A stray top-level key (for example "tag") changes nothing, so it is ignored.
        raw = {key: value for key, value in raw.items() if key in required | optional}
        if not repaired_from_truncation:
            try:
                return AIPlanningChatOutput.model_validate(raw), [], False, {}
            except ValidationError:
                pass
    updates = raw.get("state_updates", {})
    if updates is None:
        updates = {}
    if not isinstance(updates, dict):
        return None, [], False, {}

    if any(_is_caller_owned_selection_field(str(field)) for field in updates):
        # Caller-owned selections are never silently accepted or ignored.
        return None, [], True, {}

    allowed_fields = set(AIPlanningStateUpdates.model_fields)
    stripped_benign = {
        field: value for field, value in updates.items() if field not in allowed_fields
    }
    filtered_updates = {
        field: value for field, value in updates.items() if field in allowed_fields
    }

    valid_updates: dict = {}
    rejected_fields: list[str] = []
    for field_name, value in filtered_updates.items():
        try:
            validated = AIPlanningStateUpdates.model_validate({field_name: value})
        except ValidationError:
            rejected_fields.append(field_name)
            continue
        valid_updates[field_name] = validated.model_dump(
            exclude_unset=True, mode="python",
        )[field_name]

    if repaired_from_truncation and not valid_updates:
        chat_text = raw.get("chat_response")
        if isinstance(chat_text, str) and _CLAIMS_A_CHANGE.search(chat_text):
            return None, [], False, {}

    try:
        output = AIPlanningChatOutput.model_validate({
            "chat_response": raw["chat_response"],
            "state_updates": valid_updates,
            "intent": raw.get("intent"),
            "place_query": raw.get("place_query"),
            "suggested_replies": raw.get("suggested_replies", []),
        })
    except ValidationError:
        return None, [], False, {}
    return output, rejected_fields, False, stripped_benign


def _parse_planning_chat_output(
    content: str,
) -> tuple[AIPlanningChatOutput | None, list[str]]:
    """Retain valid allowlisted fields when a sibling field has bad shape."""
    output, rejected_fields, _, _ = _parse_planning_chat_output_detailed(content)
    return output, rejected_fields


_NIGHT_WORDS = {
    "zero": 0,
    "one": 1,
    "two": 2,
    "three": 3,
    "four": 4,
    "five": 5,
    "six": 6,
    "seven": 7,
    "eight": 8,
    "nine": 9,
    "ten": 10,
}
_NIGHT_NUMBER = r"\d+|zero|one|two|three|four|five|six|seven|eight|nine|ten"


def _number_from_text(value: str) -> int:
    return _NIGHT_WORDS.get(value.casefold(), int(value) if value.isdigit() else -1)


def _confirmed_night_count(data: AIChatRequest) -> int | None:
    message = data.message.casefold().strip()
    if re.search(
        r"\b(?:same[ -]?day|no overnight|without overnight|no nights?|"
        r"not staying overnight|won't stay overnight|will not stay overnight)\b",
        message,
    ):
        return 0
    if re.search(r"\bday[ -]?trip\b", message) and not re.search(
        r"\b(?:[2-9]|[1-9]\d+|two|three|four|five|six|seven|eight|nine|ten)[ -]?day[ -]?trip\b",
        message,
    ):
        return 0
    matches = re.findall(
        rf"\b({_NIGHT_NUMBER})\s*(?:nights?|overnights?(?:\s+stays?)?)\b",
        message,
    )
    if matches:
        counts = {_number_from_text(value) for value in matches}
        return counts.pop() if len(counts) == 1 else None
    if data.history and data.history[-1].role == "assistant":
        question = data.history[-1].content.casefold()
        if re.search(r"\b(?:nights?|overnights?)\b", question):
            bare_number = re.fullmatch(rf"\s*({_NIGHT_NUMBER})\s*", message)
            if bare_number:
                return _number_from_text(bare_number.group(1))
    return None


def _confirmed_return_to_origin(data: AIChatRequest) -> bool | None:
    message = data.message.casefold().strip()
    no_return_pattern = (
        r"\b(?:one[ -]?way|no return|no round[ -]?trip|not return(?:ing)?|"
        r"don't return|won't return|will not return|not going back|"
        r"don't go back|without (?:a )?return)\b"
    )
    says_no_return = re.search(no_return_pattern, message)
    says_return = re.search(
        r"\b(?:round[ -]?trip|return(?:ing)? (?:to|back|fare|bus|trip)|"
        r"go(?:ing)? back|back to|will return|include (?:the )?return fare)\b",
        re.sub(no_return_pattern, "", message),
    )
    if says_no_return and says_return:
        return None
    if says_no_return:
        return False
    if says_return:
        return True
    if data.history and data.history[-1].role == "assistant":
        question = data.history[-1].content.casefold()
        if re.search(r"\b(?:return|round[ -]?trip|back to)\b", question):
            if re.fullmatch(r"(?:yes|yes please|yep|sure)", message):
                return True
            if re.fullmatch(r"(?:no|no thanks|no thank you|nope)", message):
                return False
    return None


def _reject_unconfirmed_trip_details(
    output: AIPlanningChatOutput,
    data: AIChatRequest,
) -> tuple[AIPlanningChatOutput, list[str]]:
    updates = output.state_updates.model_dump(exclude_unset=True, mode="python")
    rejected: list[str] = []
    confirmed_values = {
        "night_count": _confirmed_night_count(data),
        "return_to_origin": _confirmed_return_to_origin(data),
    }
    for field_name, confirmed_value in confirmed_values.items():
        if field_name not in updates:
            continue
        if confirmed_value is not None and updates[field_name] == confirmed_value:
            continue
        if confirmed_value is None and data.planning_state is not None and updates[field_name] == getattr(
            data.planning_state, field_name,
        ):
            continue
        updates.pop(field_name)
        rejected.append(field_name)
    if not rejected:
        return output, []
    return output.model_copy(update={
        "state_updates": AIPlanningStateUpdates.model_validate(updates),
    }), rejected


def _next_question_is_structured(state: PlanningState) -> bool:
    missing = compute_stage(state).missing_details
    return bool(missing) and missing[0] in STRUCTURED_QUESTIONS


def _refusal_reply(
    shape_fields: list[str],
    unconfirmed_fields: list[str],
    *,
    origin_label: str | None,
    next_question: str | None,
) -> str:
    """What to say when some proposed details were not saved.

    A detail the model guessed is simply not assumed. A detail the traveler gave
    that could not be saved is named, with a way to set it. Either way the
    conversation moves on to the next question the plan really needs.
    """
    labels = {
        "origin": "starting place",
        "destination_ids": "destination",
        "total_budget": "budget",
        "budget_scope": "budget scope",
        "traveler_count": "traveler count",
        "day_count": "day count",
        "interests": "travel interests",
    }
    parts: list[str] = []
    if unconfirmed_fields:
        assumed = []
        if "night_count" in unconfirmed_fields:
            assumed.append("an overnight stay")
        if "return_to_origin" in unconfirmed_fields:
            assumed.append(f"whether you'll return to {origin_label or 'your starting place'}")
        parts.append(
            f"I haven't assumed {' or '.join(assumed)}; you can set that in the plan review."
        )
    if shape_fields:
        names = ", ".join(labels.get(field, field.replace("_", " ")) for field in shape_fields)
        parts.append(
            f"I couldn't save your {names}. Please try again or set it in the plan review."
        )
    if next_question:
        parts.append(next_question)
    return " ".join(parts)


def _build_run_result(
    *,
    run: AIGenerationRun,
    options: list,
) -> AIModelRunResult:
    return AIModelRunResult(
        ai_generation_run_id=run.ai_generation_run_id,
        model_role=run.model_role,
        model_id=run.model_id,
        status=run.status,
        validation_status=run.validation_status,
        response_time_ms=run.response_time_ms,
        prompt_tokens=run.prompt_tokens,
        completion_tokens=run.completion_tokens,
        total_tokens=run.total_tokens,
        error_message=run.error_message,
        options=options,
    )


def _apply_strict_budget_filter(
    *,
    options: list,
    total_budget: Decimal,
) -> list:
    """Keep only within-budget AI options, or the cheapest fallback if all exceed budget."""
    within_budget = [
        option
        for option in options
        if not option.is_over_budget and Decimal(option.estimated_total_cost) <= total_budget
    ]
    if within_budget:
        return sorted(within_budget, key=lambda option: option.option_number)

    cheapest = min(
        options,
        key=lambda option: (Decimal(option.estimated_total_cost), option.option_number),
    )
    warning = (
        f"All generated options exceeded the PHP {total_budget:.2f} budget; "
        "showing the lowest-cost option for adjustment."
    )
    existing_warnings = list(cheapest.quality_warnings)
    if warning not in existing_warnings:
        existing_warnings.append(warning)
    return [cheapest.model_copy(update={"quality_warnings": existing_warnings})]


def _elapsed_ms(started_at: float) -> int:
    return int((perf_counter() - started_at) * 1000)


def _sum_tokens(first: int | None, second: int | None) -> int | None:
    if first is None and second is None:
        return None
    return (first or 0) + (second or 0)


def _classify_groq_error(exc: GroqClientError) -> str:
    if isinstance(exc, GroqRateLimitError):
        return "rate_limit"
    msg = exc.message.lower()
    if "unavailable" in msg or "rejected" in msg:
        return "model_unavailable"
    if "server error" in msg:
        return "provider_server_error"
    return "provider_request_failed"
