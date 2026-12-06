"""Disconnect-shielded and async background AI job runner with FCM notifications."""

import asyncio
import logging
from typing import Any

from fastapi import status
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker

from app.core.exceptions import LakbayAPIError
from app.features.ai.models import AIGenerationRun
from app.features.ai.repository import AIItineraryRepository
from app.features.ai.schemas import (
    AIChatRequest,
    AIChatResponse,
    AIItineraryGenerateRequest,
    AIItineraryGenerateResponse,
    AIRunStatusResponse,
)
from app.features.ai.service import AIItineraryService
from app.features.notifications.service import NotificationService
from app.features.routes.service import RouteService
from app.features.users.models import User
from app.integrations.groq.client import GroqClient

logger = logging.getLogger(__name__)
_BACKGROUND_AI_TASKS: set[asyncio.Task[Any]] = set()


async def drain_background_ai_tasks() -> None:
    """Await any active in-process AI jobs cleanly (used by automated tests)."""
    while _BACKGROUND_AI_TASKS:
        pending = list(_BACKGROUND_AI_TASKS)
        await asyncio.gather(*pending, return_exceptions=True)


def _session_factory_from(session: AsyncSession) -> async_sessionmaker[AsyncSession]:
    async_engine = AsyncEngine(session.get_bind())
    return async_sessionmaker(bind=async_engine, expire_on_commit=False, autoflush=False)


def _rebuild_route_service(
    route_service: RouteService | None,
    worker_session: AsyncSession,
) -> RouteService | None:
    if route_service is None:
        return None
    if not isinstance(route_service, RouteService):
        return route_service
    return RouteService(
        worker_session,
        route_service.osrm_client,
        route_service.google_routes_client,
    )


async def _notify_run_completed(
    *,
    worker_session: AsyncSession,
    user_id: int,
    run_id: int,
    is_itinerary: bool,
    title: str,
    message: str,
) -> None:
    try:
        await NotificationService(worker_session).notify_ai_run_ready(
            recipient_user_id=user_id,
            ai_generation_run_id=run_id,
            is_itinerary=is_itinerary,
            title=title,
            message=message,
        )
    except Exception:
        logger.exception("Failed sending AI completion notification for run %s", run_id)


def _register_task(task: asyncio.Task[Any]) -> None:
    _BACKGROUND_AI_TASKS.add(task)
    task.add_done_callback(_BACKGROUND_AI_TASKS.discard)


async def run_itinerary_with_disconnect_push(
    *,
    session: AsyncSession,
    user: User,
    data: AIItineraryGenerateRequest,
    groq_client: GroqClient,
    route_service: RouteService | None,
) -> AIItineraryGenerateResponse:
    """Run itinerary generation on a worker session so client disconnect completes & pushes."""
    session_factory = _session_factory_from(session)
    user_id = user.user_id
    # Release any read-only implicit transaction held on request session before spawning.
    await session.rollback()
    state = {"disconnected": False}

    async def _worker() -> AIItineraryGenerateResponse:
        async with session_factory() as worker_session:
            worker_user = await worker_session.get(User, user_id)
            worker_routes = _rebuild_route_service(route_service, worker_session)
            svc = AIItineraryService(worker_session, groq_client, worker_routes)
            resp = await svc.generate_itinerary(user=worker_user, data=data)
            if state["disconnected"]:
                run_id = resp.selected_generation_run_id or next(
                    (r.ai_generation_run_id for r in resp.model_runs if r.status == "succeeded"),
                    None,
                )
                if run_id is not None:
                    first_title = resp.options[0].title if resp.options else "Your Davao itinerary"
                    await _notify_run_completed(
                        worker_session=worker_session,
                        user_id=user_id,
                        run_id=run_id,
                        is_itinerary=True,
                        title="Your Lakbay itinerary is ready",
                        message=f"{first_title} is ready to view.",
                    )
                    await worker_session.commit()
            return resp

    task = asyncio.create_task(_worker())
    _register_task(task)
    try:
        return await asyncio.shield(task)
    except asyncio.CancelledError:
        state["disconnected"] = True
        raise


async def run_chat_with_disconnect_push(
    *,
    session: AsyncSession,
    user: User,
    data: AIChatRequest,
    groq_client: GroqClient,
    route_service: RouteService | None,
) -> AIChatResponse:
    """Run AI chat on a worker session so client disconnect completes & pushes."""
    session_factory = _session_factory_from(session)
    user_id = user.user_id
    await session.rollback()
    state = {"disconnected": False}

    async def _worker() -> AIChatResponse:
        async with session_factory() as worker_session:
            worker_user = await worker_session.get(User, user_id)
            worker_routes = _rebuild_route_service(route_service, worker_session)
            svc = AIItineraryService(worker_session, groq_client, worker_routes)
            resp = await svc.chat(user=worker_user, data=data)
            if state["disconnected"]:
                preview = resp.chat_response.strip().replace("\n", " ")
                if len(preview) > 110:
                    preview = f"{preview[:107]}..."
                await _notify_run_completed(
                    worker_session=worker_session,
                    user_id=user_id,
                    run_id=resp.ai_generation_run_id,
                    is_itinerary=False,
                    title="Lakbay AI finished replying",
                    message=preview or "Tap to read your answer.",
                )
                await worker_session.commit()
            return resp

    task = asyncio.create_task(_worker())
    _register_task(task)
    try:
        return await asyncio.shield(task)
    except asyncio.CancelledError:
        state["disconnected"] = True
        raise


async def enqueue_itinerary_job(
    *,
    session: AsyncSession,
    user: User,
    data: AIItineraryGenerateRequest,
    groq_client: GroqClient,
    route_service: RouteService | None,
) -> AIRunStatusResponse:
    """Create a pending AIGenerationRun row and dispatch generation in background."""
    repo = AIItineraryRepository(session)
    placeholder = await repo.create_generation_run(
        user_id=user.user_id,
        request_purpose="itinerary_generation",
        model_role=data.model_role,
        model_id="pending",
        prompt_version="async_job_v1",
        input_summary={
            "day_count": data.day_count,
            "destination_ids": list(data.destination_ids),
            "async_job": True,
        },
        fallback_used=False,
    )
    await session.commit()
    await session.refresh(placeholder)
    run_id = placeholder.ai_generation_run_id
    session_factory = _session_factory_from(session)
    user_id = user.user_id

    async def _job() -> None:
        async with session_factory() as worker_session:
            worker_user = await worker_session.get(User, user_id)
            if worker_user is None:
                return
            try:
                worker_routes = _rebuild_route_service(route_service, worker_session)
                svc = AIItineraryService(worker_session, groq_client, worker_routes)
                resp = await svc.generate_itinerary(user=worker_user, data=data)
                row = await worker_session.get(AIGenerationRun, run_id)
                if row is not None:
                    first_title = resp.options[0].title if resp.options else "Your Davao itinerary"
                    await _notify_run_completed(
                        worker_session=worker_session,
                        user_id=user_id,
                        run_id=run_id,
                        is_itinerary=True,
                        title="Your Lakbay itinerary is ready",
                        message=f"{first_title} is ready to view.",
                    )
                    row.status = "succeeded"
                    row.validation_status = "valid"
                    row.model_id = resp.model_runs[-1].model_id if resp.model_runs else row.model_id
                    row.result_payload = resp.model_dump(mode="json")
                    await worker_session.commit()
            except Exception as exc:
                await worker_session.rollback()
                failed_row = await worker_session.get(AIGenerationRun, run_id)
                if failed_row is not None:
                    failed_row.status = "failed"
                    failed_row.validation_status = "not_run"
                    failed_row.error_message = str(exc)[:1000]
                    await worker_session.commit()

    _register_task(asyncio.create_task(_job()))
    return AIRunStatusResponse.model_validate(placeholder)


async def enqueue_chat_job(
    *,
    session: AsyncSession,
    user: User,
    data: AIChatRequest,
    groq_client: GroqClient,
    route_service: RouteService | None,
) -> AIRunStatusResponse:
    """Create a pending AIGenerationRun row for chat and dispatch in background."""
    repo = AIItineraryRepository(session)
    placeholder = await repo.create_generation_run(
        user_id=user.user_id,
        request_purpose="travel_chat",
        model_role=data.model_role,
        model_id="pending",
        prompt_version="async_job_v1",
        input_summary={"async_job": True, "has_planning_state": data.planning_state is not None},
        fallback_used=False,
    )
    await session.commit()
    await session.refresh(placeholder)
    run_id = placeholder.ai_generation_run_id
    session_factory = _session_factory_from(session)
    user_id = user.user_id

    async def _job() -> None:
        async with session_factory() as worker_session:
            worker_user = await worker_session.get(User, user_id)
            if worker_user is None:
                return
            try:
                worker_routes = _rebuild_route_service(route_service, worker_session)
                svc = AIItineraryService(worker_session, groq_client, worker_routes)
                resp = await svc.chat(user=worker_user, data=data)
                row = await worker_session.get(AIGenerationRun, run_id)
                if row is not None:
                    preview = resp.chat_response.strip().replace("\n", " ")
                    if len(preview) > 110:
                        preview = f"{preview[:107]}..."
                    await _notify_run_completed(
                        worker_session=worker_session,
                        user_id=user_id,
                        run_id=run_id,
                        is_itinerary=False,
                        title="Lakbay AI finished replying",
                        message=preview or "Tap to read your answer.",
                    )
                    row.status = "succeeded"
                    row.validation_status = "valid"
                    row.model_id = resp.model_id
                    row.result_payload = resp.model_dump(mode="json")
                    await worker_session.commit()
            except Exception as exc:
                await worker_session.rollback()
                failed_row = await worker_session.get(AIGenerationRun, run_id)
                if failed_row is not None:
                    failed_row.status = "failed"
                    failed_row.validation_status = "not_run"
                    failed_row.error_message = str(exc)[:1000]
                    await worker_session.commit()

    _register_task(asyncio.create_task(_job()))
    return AIRunStatusResponse.model_validate(placeholder)


async def fetch_run_status(
    *,
    session: AsyncSession,
    user: User,
    run_id: int,
) -> AIRunStatusResponse:
    row = await AIItineraryRepository(session).get_run_for_user(
        run_id=run_id,
        user_id=user.user_id,
    )
    if row is None:
        raise LakbayAPIError(
            "AI generation run was not found.",
            code="ai_run_not_found",
            status_code=status.HTTP_404_NOT_FOUND,
        )
    return AIRunStatusResponse.model_validate(row)


async def fetch_recent_ready_runs(
    *,
    session: AsyncSession,
    user: User,
    limit: int = 5,
) -> list[AIRunStatusResponse]:
    rows = await AIItineraryRepository(session).list_recent_ready_runs(
        user_id=user.user_id,
        limit=limit,
    )
    return [AIRunStatusResponse.model_validate(row) for row in rows]
