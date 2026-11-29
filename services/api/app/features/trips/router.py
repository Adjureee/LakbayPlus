from typing import Annotated

from fastapi import APIRouter, Depends, Query, Response, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.dependencies import get_current_user
from app.db.session import get_db_session
from app.features.trips.schemas import (
    TripCreate,
    TripFromAIOptionCreate,
    TripInvitationResponse,
    TripItineraryReplaceRequest,
    TripListItemResponse,
    TripMemberCreate,
    TripMemberResponse,
    TripMemberUpdate,
    TripResponse,
    TripRouteCreate,
    TripRouteResponse,
    TripTaskCreate,
    TripTaskResponse,
    TripTaskStatus,
    TripTaskUpdate,
    TripUpdate,
)
from app.features.trips.service import TripService
from app.features.trips.timeline_schemas import (
    TripTimelineHistory,
    TripTimelineRevisionResponse,
    TripTimelineSave,
)
from app.features.trips.timeline_service import TripTimelineService
from app.features.planning.dependencies import get_optional_draft_route_service
from app.features.routes.service import RouteService
from app.features.users.models import User

router = APIRouter(prefix="/trips", tags=["trips"])


# Declared first so "/trips/invitations" is not read as a trip id.
@router.get(
    "/invitations",
    response_model=list[TripInvitationResponse],
    summary="List my trip invitations",
    description="Protected endpoint that lists trips the current user has been invited to.",
)
async def list_my_invitations(
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> list[TripInvitationResponse]:
    return await TripService(session).list_invitations(user=current_user)


@router.post(
    "/{trip_id}/invitation/accept",
    response_model=TripMemberResponse,
    summary="Accept a trip invitation",
    description="Protected endpoint. The invited traveler joins the trip.",
)
async def accept_trip_invitation(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripMemberResponse:
    member = await TripService(session).answer_invitation(
        user=current_user, trip_id=trip_id, accept=True,
    )
    assert member is not None
    return member


@router.post(
    "/{trip_id}/invitation/decline",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Decline a trip invitation",
    description="Protected endpoint. The invited traveler turns the invitation down.",
)
async def decline_trip_invitation(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> Response:
    await TripService(session).answer_invitation(
        user=current_user, trip_id=trip_id, accept=False,
    )
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post(
    "",
    response_model=TripResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create trip",
    description=(
        "Protected endpoint that saves a user's selected destinations and "
        "optional itinerary days as a real trip. The creator is added as the "
        "owner member for Phase 8 collaboration."
    ),
)
async def create_trip(
    data: TripCreate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripResponse:
    return await TripService(session).create_trip(user=current_user, data=data)


@router.post(
    "/from-ai-option",
    response_model=TripResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Save a selected planning itinerary",
    description="Save one validated option from the current user's planning generation run, with its cost and route snapshot.",
)
async def create_trip_from_ai_option(
    data: TripFromAIOptionCreate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripResponse:
    return await TripService(session).create_from_ai_option(user=current_user, data=data)


@router.get(
    "",
    response_model=list[TripListItemResponse],
    summary="List my trips",
    description=(
        "Protected endpoint that lists trips owned by the current user. "
        "Archived trips are hidden by default."
    ),
)
async def list_trips(
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
    include_archived: bool = False,
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
) -> list[TripListItemResponse]:
    return await TripService(session).list_trips(
        user=current_user,
        include_archived=include_archived,
        limit=limit,
        offset=offset,
    )


@router.get(
    "/{trip_id}",
    response_model=TripResponse,
    summary="Get my trip",
    description=(
        "Protected endpoint that returns one trip with destinations, itinerary "
        "days, activities, and an optional saved route summary."
    ),
)
async def get_trip(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripResponse:
    return await TripService(session).get_trip(user=current_user, trip_id=trip_id)


@router.patch(
    "/{trip_id}",
    response_model=TripResponse,
    summary="Update my trip",
    description=(
        "Protected endpoint for editing trip metadata such as title, dates, "
        "budget, notes, traveler count, or status."
    ),
)
async def update_trip(
    trip_id: int,
    data: TripUpdate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripResponse:
    return await TripService(session).update_trip(
        user=current_user,
        trip_id=trip_id,
        data=data,
    )


@router.put(
    "/{trip_id}/itinerary",
    response_model=TripResponse,
    summary="Replace trip itinerary days and stops",
    description=(
        "Protected endpoint for owners and organizers to persist day-by-day "
        "itinerary edits (added catalog or custom stops, reordered or moved "
        "stops, durations, pins, and costs) and recompute trip destinations."
    ),
)
async def replace_trip_itinerary(
    trip_id: int,
    data: TripItineraryReplaceRequest,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripResponse:
    return await TripService(session).replace_trip_itinerary(
        user=current_user,
        trip_id=trip_id,
        data=data,
    )


@router.delete(
    "/{trip_id}",
    response_model=TripResponse,
    summary="Archive my trip",
    description=(
        "Protected soft delete. The trip remains in the database and is marked "
        "as archived instead of being permanently removed."
    ),
)
async def delete_trip(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripResponse:
    return await TripService(session).archive_trip(user=current_user, trip_id=trip_id)


@router.post(
    "/{trip_id}/archive",
    response_model=TripResponse,
    summary="Archive my trip",
    description="Protected endpoint that marks a trip as archived.",
)
async def archive_trip(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripResponse:
    return await TripService(session).archive_trip(user=current_user, trip_id=trip_id)


@router.post(
    "/{trip_id}/route",
    response_model=TripRouteResponse,
    summary="Save trip route summary",
    description=(
        "Protected endpoint that saves or replaces the route summary for a trip. "
        "Use the response from Phase 6 route preview or optimization as the body."
    ),
)
async def save_trip_route(
    trip_id: int,
    data: TripRouteCreate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripRouteResponse:
    return await TripService(session).save_route(
        user=current_user,
        trip_id=trip_id,
        data=data,
    )


@router.get(
    "/{trip_id}/route",
    response_model=TripRouteResponse,
    summary="Get saved trip route",
    description="Protected endpoint that returns the saved route summary for a trip.",
)
async def get_trip_route(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripRouteResponse:
    return await TripService(session).get_route(user=current_user, trip_id=trip_id)


@router.get(
    "/{trip_id}/members",
    response_model=list[TripMemberResponse],
    summary="List trip members",
    description="Protected endpoint that lists active members for a shared trip.",
)
async def list_trip_members(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> list[TripMemberResponse]:
    return await TripService(session).list_members(user=current_user, trip_id=trip_id)


@router.post(
    "/{trip_id}/members",
    response_model=TripMemberResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Invite a trip member",
    description=(
        "Protected endpoint that invites an existing user to a trip by email or "
        "username. The person is notified and joins when they accept. The trip "
        "owner or an organizer can invite."
    ),
)
async def add_trip_member(
    trip_id: int,
    data: TripMemberCreate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripMemberResponse:
    return await TripService(session).add_member(
        user=current_user,
        trip_id=trip_id,
        data=data,
    )


@router.patch(
    "/{trip_id}/members/{member_id}",
    response_model=TripMemberResponse,
    summary="Update trip member",
    description="Protected endpoint that changes a trip member role.",
)
async def update_trip_member(
    trip_id: int,
    member_id: int,
    data: TripMemberUpdate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripMemberResponse:
    return await TripService(session).update_member(
        user=current_user,
        trip_id=trip_id,
        member_id=member_id,
        data=data,
    )


@router.post(
    "/{trip_id}/members/{member_id}/resend",
    response_model=TripMemberResponse,
    summary="Resend pending trip invitation",
    description=(
        "Protected endpoint that creates a fresh invitation notification (and "
        "push notification when configured) for an invited trip member."
    ),
)
async def resend_trip_member_invitation(
    trip_id: int,
    member_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripMemberResponse:
    return await TripService(session).resend_invitation(
        user=current_user,
        trip_id=trip_id,
        member_id=member_id,
    )


@router.delete(
    "/{trip_id}/members/{member_id}",
    response_model=TripMemberResponse,
    summary="Remove trip member",
    description="Protected endpoint that removes a member from shared trip access.",
)
async def remove_trip_member(
    trip_id: int,
    member_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripMemberResponse:
    return await TripService(session).remove_member(
        user=current_user,
        trip_id=trip_id,
        member_id=member_id,
    )


@router.get(
    "/{trip_id}/tasks",
    response_model=list[TripTaskResponse],
    summary="List trip tasks",
    description=(
        "Protected endpoint that lists collaboration tasks for a shared trip. "
        "Use status and assigned_to_me filters for simple Flutter task views."
    ),
)
async def list_trip_tasks(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
    task_status: TripTaskStatus | None = Query(default=None, alias="status"),
    assigned_to_me: bool = False,
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
) -> list[TripTaskResponse]:
    return await TripService(session).list_tasks(
        user=current_user,
        trip_id=trip_id,
        task_status=task_status,
        assigned_to_me=assigned_to_me,
        limit=limit,
        offset=offset,
    )


@router.post(
    "/{trip_id}/tasks",
    response_model=TripTaskResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create trip task",
    description="Protected endpoint that creates a task for a shared trip.",
)
async def create_trip_task(
    trip_id: int,
    data: TripTaskCreate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripTaskResponse:
    return await TripService(session).create_task(
        user=current_user,
        trip_id=trip_id,
        data=data,
    )


@router.get(
    "/{trip_id}/tasks/{task_id}",
    response_model=TripTaskResponse,
    summary="Get trip task",
    description="Protected endpoint that returns one task from a shared trip.",
)
async def get_trip_task(
    trip_id: int,
    task_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripTaskResponse:
    return await TripService(session).get_task(
        user=current_user,
        trip_id=trip_id,
        task_id=task_id,
    )


@router.patch(
    "/{trip_id}/tasks/{task_id}",
    response_model=TripTaskResponse,
    summary="Update trip task",
    description="Protected endpoint that updates task fields or marks a task complete.",
)
async def update_trip_task(
    trip_id: int,
    task_id: int,
    data: TripTaskUpdate,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripTaskResponse:
    return await TripService(session).update_task(
        user=current_user,
        trip_id=trip_id,
        task_id=task_id,
        data=data,
    )


@router.delete(
    "/{trip_id}/tasks/{task_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete trip task",
    description="Protected endpoint that deletes a task from a shared trip.",
)
async def delete_trip_task(
    trip_id: int,
    task_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> Response:
    await TripService(session).delete_task(
        user=current_user,
        trip_id=trip_id,
        task_id=task_id,
    )

    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post(
    "/{trip_id}/timeline",
    response_model=TripTimelineRevisionResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Save a revision of the trip's itinerary timeline",
    description=(
        "The server builds the timeline from the planning state and stores it as the next "
        "revision, with a plain-language list of what changed since the previous one. The "
        "client never sends a finished timeline. Needs permission to manage the trip."
    ),
)
async def save_trip_timeline(
    trip_id: int,
    data: TripTimelineSave,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
    route_service: Annotated[RouteService | None, Depends(get_optional_draft_route_service)],
) -> TripTimelineRevisionResponse:
    return await TripTimelineService(session, route_service).save(
        user=current_user, trip_id=trip_id, data=data,
    )


@router.get(
    "/{trip_id}/timeline",
    response_model=TripTimelineHistory,
    summary="Get the trip's latest timeline and its revision log",
)
async def get_trip_timeline(
    trip_id: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripTimelineHistory:
    return await TripTimelineService(session).history(user=current_user, trip_id=trip_id)


@router.get(
    "/{trip_id}/timeline/revisions/{revision}",
    response_model=TripTimelineRevisionResponse,
    summary="Get one saved revision of the trip's timeline",
)
async def get_trip_timeline_revision(
    trip_id: int,
    revision: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripTimelineRevisionResponse:
    return await TripTimelineService(session).revision(
        user=current_user, trip_id=trip_id, revision=revision,
    )


@router.post(
    "/{trip_id}/timeline/revisions/{revision}/restore",
    response_model=TripTimelineRevisionResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Restore an older revision of the trip's timeline",
    description=(
        "Saves the chosen revision again as the newest one, exactly as it was stored. The "
        "log is append-only: the older revision stays, and the new one starts its changes "
        "with 'Restored revision N.'. Needs permission to manage the trip; an archived trip "
        "is read-only, and restoring the latest revision is refused."
    ),
)
async def restore_trip_timeline_revision(
    trip_id: int,
    revision: int,
    session: Annotated[AsyncSession, Depends(get_db_session)],
    current_user: Annotated[User, Depends(get_current_user)],
) -> TripTimelineRevisionResponse:
    return await TripTimelineService(session).restore(
        user=current_user, trip_id=trip_id, revision=revision,
    )
