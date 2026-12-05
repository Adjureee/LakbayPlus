from datetime import UTC, datetime
from decimal import Decimal

from fastapi import status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.exceptions import LakbayAPIError
from app.features.expenses.models import TripExpense
from app.features.notifications.models import Notification, UserDeviceToken
from app.features.notifications.repository import NotificationRepository
from app.features.notifications.schemas import (
    DeviceTokenRegisterRequest,
    DeviceTokenResponse,
    NotificationCreate,
    NotificationEventType,
    NotificationReadAllResponse,
    NotificationResponse,
    NotificationUnreadCountResponse,
)
from app.features.trips.models import Trip, TripMember, TripTask
from app.features.users.models import User
from app.integrations.push import get_fcm_client


class NotificationService:
    def __init__(self, session: AsyncSession) -> None:
        self.session = session
        self.notifications = NotificationRepository(session)

    async def list_notifications(
        self,
        *,
        user: User,
        unread_only: bool,
        event_type: NotificationEventType | None,
        trip_id: int | None,
        limit: int,
        offset: int,
    ) -> list[NotificationResponse]:
        notifications = await self.notifications.list_notifications(
            recipient_user_id=user.user_id,
            unread_only=unread_only,
            event_type=event_type,
            trip_id=trip_id,
            limit=limit,
            offset=offset,
        )

        return [_notification_response(notification) for notification in notifications]

    async def unread_count(self, *, user: User) -> NotificationUnreadCountResponse:
        unread_count = await self.notifications.unread_count(
            recipient_user_id=user.user_id,
        )

        return NotificationUnreadCountResponse(
            user_id=user.user_id,
            unread_count=unread_count,
        )

    async def mark_read(
        self,
        *,
        user: User,
        notification_id: int,
    ) -> NotificationResponse:
        notification = await self._require_notification(
            user=user,
            notification_id=notification_id,
        )

        if notification.read_at is None:
            now = datetime.now(UTC)
            notification.read_at = now
            notification.updated_at = now
            await self.session.commit()
            notification = await self._require_notification(
                user=user,
                notification_id=notification_id,
            )

        return _notification_response(notification)

    async def mark_all_read(self, *, user: User) -> NotificationReadAllResponse:
        updated_count = await self.notifications.mark_all_read(
            recipient_user_id=user.user_id,
        )
        await self.session.commit()
        unread_count = await self.notifications.unread_count(
            recipient_user_id=user.user_id,
        )

        return NotificationReadAllResponse(
            updated_count=updated_count,
            unread_count=unread_count,
        )

    async def delete_notification(
        self,
        *,
        user: User,
        notification_id: int,
    ) -> NotificationResponse:
        notification = await self._require_notification(
            user=user,
            notification_id=notification_id,
        )
        notification.status = "deleted"
        notification.updated_at = datetime.now(UTC)
        await self.session.commit()

        return _notification_response(notification)

    async def create_many(
        self,
        payloads: list[NotificationCreate],
    ) -> list[Notification]:
        notifications = [
            Notification(
                recipient_user_id=payload.recipient_user_id,
                actor_user_id=payload.actor_user_id,
                trip_id=payload.trip_id,
                event_type=payload.event_type,
                title=payload.title,
                message=payload.message,
                entity_type=payload.entity_type,
                entity_id=payload.entity_id,
                metadata_=payload.metadata,
                status="active",
            )
            for payload in _dedupe_payloads(payloads)
        ]

        created = await self.notifications.add_notifications(notifications)
        await self._dispatch_push_for_notifications(created)
        return created

    async def register_device_token(
        self,
        *,
        user: User,
        data: DeviceTokenRegisterRequest,
    ) -> DeviceTokenResponse:
        token = await self.notifications.upsert_device_token(
            user_id=user.user_id,
            platform=data.platform,
            device_token=data.device_token.strip(),
        )
        await self.session.commit()
        return _device_token_response(token)

    async def unregister_device_token(
        self,
        *,
        user: User,
        device_token: str,
    ) -> int:
        count = await self.notifications.deactivate_device_token(
            user_id=user.user_id,
            device_token=device_token.strip(),
        )
        await self.session.commit()
        return count

    async def _dispatch_push_for_notifications(
        self,
        notifications: list[Notification],
    ) -> None:
        if not notifications:
            return
        client = get_fcm_client()
        if not client.is_configured:
            return
        recipient_ids = sorted({n.recipient_user_id for n in notifications})
        tokens = await self.notifications.list_active_device_tokens(
            user_ids=recipient_ids,
        )
        if not tokens:
            return
        tokens_by_user: dict[int, list[str]] = {}
        for row in tokens:
            tokens_by_user.setdefault(row.user_id, []).append(row.device_token)
        messages: list[dict] = []
        for n in notifications:
            for dev_tok in tokens_by_user.get(n.recipient_user_id, ()):
                messages.append(
                    {
                        "device_token": dev_tok,
                        "title": n.title,
                        "body": n.message,
                        "data": {
                            "notification_id": str(n.notification_id),
                            "event_type": str(n.event_type),
                            "trip_id": str(n.trip_id or ""),
                            "actor_user_id": str(n.actor_user_id or ""),
                            "entity_type": str(n.entity_type or ""),
                            "entity_id": str(n.entity_id or ""),
                        },
                    }
                )
        await client.send_notifications(messages)
        # Firebase says these devices will never receive anything again (app
        # uninstalled, token rotated): stop sending to them.
        for user_id, device_tokens in tokens_by_user.items():
            for device_token in device_tokens:
                if device_token in client.invalid_tokens:
                    await self.notifications.deactivate_device_token(
                        user_id=user_id, device_token=device_token,
                    )

    async def notify_friend_request(
        self,
        *,
        actor: User,
        recipient_user_id: int,
        friendship_id: int,
    ) -> None:
        if recipient_user_id == actor.user_id:
            return
        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=recipient_user_id,
                    actor_user_id=actor.user_id,
                    trip_id=None,
                    event_type="friend_request",
                    title="New friend request",
                    message=f"{actor.full_name} sent you a friend request.",
                    entity_type="friendship",
                    entity_id=friendship_id,
                    metadata={
                        "friendship_id": friendship_id,
                        "actor_full_name": actor.full_name,
                        "actor_username": actor.username,
                        "actor_avatar_url": actor.avatar_url,
                    },
                )
            ]
        )

    async def notify_friend_accepted(
        self,
        *,
        actor: User,
        recipient_user_id: int,
        friendship_id: int,
    ) -> None:
        if recipient_user_id == actor.user_id:
            return
        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=recipient_user_id,
                    actor_user_id=actor.user_id,
                    trip_id=None,
                    event_type="friend_request_accepted",
                    title="Friend request accepted",
                    message=f"{actor.full_name} accepted your friend request.",
                    entity_type="friendship",
                    entity_id=friendship_id,
                    metadata={
                        "friendship_id": friendship_id,
                        "actor_full_name": actor.full_name,
                        "actor_username": actor.username,
                        "actor_avatar_url": actor.avatar_url,
                    },
                )
            ]
        )

    async def notify_ai_run_ready(
        self,
        *,
        recipient_user_id: int,
        ai_generation_run_id: int,
        is_itinerary: bool,
        title: str,
        message: str,
    ) -> None:
        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=recipient_user_id,
                    actor_user_id=None,
                    trip_id=None,
                    event_type="ai_itinerary_ready" if is_itinerary else "ai_chat_ready",
                    title=title,
                    message=message,
                    entity_type="ai_run",
                    entity_id=ai_generation_run_id,
                    metadata={
                        "ai_generation_run_id": ai_generation_run_id,
                        "target_screen": "chat",
                    },
                )
            ]
        )

    async def notify_trip_member_added(
        self,
        *,
        actor: User,
        trip: Trip,
        member: TripMember,
    ) -> None:
        if member.user_id == actor.user_id:
            return

        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=member.user_id,
                    actor_user_id=actor.user_id,
                    trip_id=trip.trip_id,
                    event_type="trip_member_added",
                    title="Added to trip",
                    message=f"{actor.full_name} added you to {trip.title}.",
                    entity_type="trip_member",
                    entity_id=member.trip_member_id,
                    metadata=_notification_metadata(
                        actor=actor,
                        trip=trip,
                        values={
                            "trip_member_id": member.trip_member_id,
                            "role": member.role,
                        },
                    ),
                )
            ]
        )

    async def notify_trip_invitation(
        self,
        *,
        actor: User,
        trip: Trip,
        member: TripMember,
    ) -> None:
        """Tell the invitee they can accept or decline. Never notifies the inviter."""
        if member.user_id == actor.user_id:
            return

        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=member.user_id,
                    actor_user_id=actor.user_id,
                    trip_id=trip.trip_id,
                    event_type="trip_invitation",
                    title="Trip invitation",
                    message=f"{actor.full_name} invited you to join {trip.title}.",
                    entity_type="trip_member",
                    entity_id=member.trip_member_id,
                    metadata=_notification_metadata(
                        actor=actor,
                        trip=trip,
                        values={
                            "trip_member_id": member.trip_member_id,
                            "role": member.role,
                        },
                    ),
                )
            ]
        )

    async def notify_invitation_answered(
        self,
        *,
        invitee: User,
        trip: Trip,
        member: TripMember,
        accepted: bool,
    ) -> None:
        """Tell the trip owner how the invitee answered."""
        if trip.owner_user_id == invitee.user_id:
            return

        verb = "accepted" if accepted else "declined"
        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=trip.owner_user_id,
                    actor_user_id=invitee.user_id,
                    trip_id=trip.trip_id,
                    event_type=(
                        "trip_invitation_accepted" if accepted else "trip_invitation_declined"
                    ),
                    title=f"Invitation {verb}",
                    message=f"{invitee.full_name} {verb} your invitation to {trip.title}.",
                    entity_type="trip_member",
                    entity_id=member.trip_member_id,
                    metadata=_notification_metadata(
                        actor=invitee,
                        trip=trip,
                        values={"trip_member_id": member.trip_member_id},
                    ),
                )
            ]
        )

    async def notify_trip_updated(
        self,
        *,
        actor: User,
        trip: Trip,
        changed_fields: list[str],
    ) -> None:
        await self._notify_active_trip_members(
            actor=actor,
            trip=trip,
            event_type="trip_updated",
            title="Trip updated",
            message=f"{actor.full_name} updated {trip.title}.",
            entity_type="trip",
            entity_id=trip.trip_id,
            metadata={"changed_fields": sorted(changed_fields)},
        )

    async def notify_trip_route_updated(
        self,
        *,
        actor: User,
        trip: Trip,
    ) -> None:
        route = trip.route
        await self._notify_active_trip_members(
            actor=actor,
            trip=trip,
            event_type="trip_route_updated",
            title="Trip route updated",
            message=f"{actor.full_name} updated the route for {trip.title}.",
            entity_type="trip_route",
            entity_id=(route.trip_route_id if route is not None else None),
            metadata=(
                {
                    "travel_mode": route.travel_mode,
                    "route_provider": route.route_provider,
                    "total_distance_km": _decimal_to_string(route.total_distance_km),
                    "total_duration_minutes": route.total_duration_minutes,
                }
                if route is not None
                else {}
            ),
        )

    async def notify_task_assigned(
        self,
        *,
        actor: User,
        trip: Trip,
        task: TripTask,
        assigned_member: TripMember | None,
    ) -> None:
        if assigned_member is None or assigned_member.user_id == actor.user_id:
            return

        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=assigned_member.user_id,
                    actor_user_id=actor.user_id,
                    trip_id=trip.trip_id,
                    event_type="task_assigned",
                    title="New task assigned",
                    message=f"{actor.full_name} assigned you a task: {task.title}.",
                    entity_type="trip_task",
                    entity_id=task.trip_task_id,
                    metadata=_notification_metadata(
                        actor=actor,
                        trip=trip,
                        values={
                            "trip_task_id": task.trip_task_id,
                            "task_title": task.title,
                            "status": task.status,
                        },
                    ),
                )
            ]
        )

    async def notify_task_updated(
        self,
        *,
        actor: User,
        trip: Trip,
        task: TripTask,
        assigned_member: TripMember | None,
        changed_fields: list[str],
    ) -> None:
        if assigned_member is None or assigned_member.user_id == actor.user_id:
            return

        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=assigned_member.user_id,
                    actor_user_id=actor.user_id,
                    trip_id=trip.trip_id,
                    event_type="task_updated",
                    title="Task updated",
                    message=f"{actor.full_name} updated a task: {task.title}.",
                    entity_type="trip_task",
                    entity_id=task.trip_task_id,
                    metadata=_notification_metadata(
                        actor=actor,
                        trip=trip,
                        values={
                            "trip_task_id": task.trip_task_id,
                            "task_title": task.title,
                            "status": task.status,
                            "changed_fields": sorted(changed_fields),
                        },
                    ),
                )
            ]
        )

    async def notify_expense_created(
        self,
        *,
        actor: User,
        trip: Trip,
        expense: TripExpense,
    ) -> None:
        await self._notify_expense_event(
            actor=actor,
            trip=trip,
            expense=expense,
            event_type="expense_created",
            title="New expense added",
            message=f"{actor.full_name} added an expense: {expense.title}.",
        )

    async def notify_expense_updated(
        self,
        *,
        actor: User,
        trip: Trip,
        expense: TripExpense,
        changed_fields: list[str],
    ) -> None:
        await self._notify_expense_event(
            actor=actor,
            trip=trip,
            expense=expense,
            event_type="expense_updated",
            title="Expense updated",
            message=f"{actor.full_name} updated an expense: {expense.title}.",
            extra_metadata={"changed_fields": sorted(changed_fields)},
        )

    async def notify_expense_voided(
        self,
        *,
        actor: User,
        trip: Trip,
        expense: TripExpense,
    ) -> None:
        await self._notify_expense_event(
            actor=actor,
            trip=trip,
            expense=expense,
            event_type="expense_voided",
            title="Expense voided",
            message=f"{actor.full_name} voided an expense: {expense.title}.",
        )

    async def notify_budget_threshold(
        self,
        *,
        actor: User,
        trip: Trip,
        total_spent: Decimal,
        percent_used: Decimal,
    ) -> None:
        if trip.total_budget <= 0 or percent_used < Decimal("80.00"):
            return

        exceeded = total_spent > trip.total_budget
        alert_type = "budget_exceeded" if exceeded else "budget_threshold_80"
        title = "Trip budget exceeded" if exceeded else "80% trip budget warning"
        message = (
            f"{trip.title} reached {percent_used:.0f}% of its "
            f"PHP {trip.total_budget:.2f} budget (PHP {total_spent:.2f} spent)."
        )
        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=member.user_id,
                    actor_user_id=actor.user_id,
                    trip_id=trip.trip_id,
                    event_type="trip_updated",
                    title=title,
                    message=message,
                    entity_type="trip",
                    entity_id=trip.trip_id,
                    metadata=_notification_metadata(
                        actor=actor,
                        trip=trip,
                        values={
                            "alert_type": alert_type,
                            "total_budget": _decimal_to_string(trip.total_budget),
                            "total_spent": _decimal_to_string(total_spent),
                            "percent_used": _decimal_to_string(percent_used),
                        },
                    ),
                )
                for member in _active_members(trip)
            ]
        )

    async def _notify_expense_event(
        self,
        *,
        actor: User,
        trip: Trip,
        expense: TripExpense,
        event_type: NotificationEventType,
        title: str,
        message: str,
        extra_metadata: dict | None = None,
    ) -> None:
        metadata = {
            "trip_expense_id": expense.trip_expense_id,
            "expense_title": expense.title,
            "category": expense.category,
            "amount": _decimal_to_string(expense.amount),
            "status": expense.status,
        }
        metadata.update(extra_metadata or {})
        await self._notify_active_trip_members(
            actor=actor,
            trip=trip,
            event_type=event_type,
            title=title,
            message=message,
            entity_type="trip_expense",
            entity_id=expense.trip_expense_id,
            metadata=metadata,
        )

    async def _notify_active_trip_members(
        self,
        *,
        actor: User,
        trip: Trip,
        event_type: NotificationEventType,
        title: str,
        message: str,
        entity_type: str,
        entity_id: int | None,
        metadata: dict,
    ) -> None:
        if entity_id is None:
            return

        await self.create_many(
            [
                NotificationCreate(
                    recipient_user_id=member.user_id,
                    actor_user_id=actor.user_id,
                    trip_id=trip.trip_id,
                    event_type=event_type,
                    title=title,
                    message=message,
                    entity_type=entity_type,
                    entity_id=entity_id,
                    metadata=_notification_metadata(
                        actor=actor,
                        trip=trip,
                        values=metadata,
                    ),
                )
                for member in _active_members(trip)
                if member.user_id != actor.user_id
            ]
        )

    async def _require_notification(
        self,
        *,
        user: User,
        notification_id: int,
    ) -> Notification:
        notification = await self.notifications.get_notification_for_user(
            recipient_user_id=user.user_id,
            notification_id=notification_id,
        )

        if notification is None:
            raise LakbayAPIError(
                "Notification was not found.",
                code="notification_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )

        return notification


def _notification_response(notification: Notification) -> NotificationResponse:
    metadata = notification.metadata_ or {}

    return NotificationResponse(
        notification_id=notification.notification_id,
        recipient_user_id=notification.recipient_user_id,
        actor_user_id=notification.actor_user_id,
        actor_full_name=(
            metadata.get("actor_full_name")
            or (notification.actor.full_name if notification.actor is not None else None)
        ),
        trip_id=notification.trip_id,
        trip_title=(
            metadata.get("trip_title")
            or (notification.trip.title if notification.trip is not None else None)
        ),
        event_type=notification.event_type,
        title=notification.title,
        message=notification.message,
        entity_type=notification.entity_type,
        entity_id=notification.entity_id,
        metadata=metadata,
        is_read=notification.read_at is not None,
        read_at=notification.read_at,
        status=notification.status,
        created_at=notification.created_at,
        updated_at=notification.updated_at,
    )


def _active_members(trip: Trip) -> list[TripMember]:
    return [member for member in trip.members if member.status == "active"]


def _dedupe_payloads(payloads: list[NotificationCreate]) -> list[NotificationCreate]:
    seen_recipients: set[int] = set()
    deduped: list[NotificationCreate] = []

    for payload in payloads:
        if payload.recipient_user_id in seen_recipients:
            continue

        seen_recipients.add(payload.recipient_user_id)
        deduped.append(payload)

    return deduped


def _notification_metadata(
    *,
    actor: User,
    trip: Trip,
    values: dict,
) -> dict:
    return {
        **values,
        "actor_full_name": actor.full_name,
        "trip_title": trip.title,
    }


def _decimal_to_string(value: Decimal) -> str:
    return str(value)


def _device_token_response(row: UserDeviceToken) -> DeviceTokenResponse:
    return DeviceTokenResponse(
        device_token_id=row.device_token_id,
        user_id=row.user_id,
        platform=row.platform,  # type: ignore[arg-type]
        device_token=row.device_token,
        is_active=row.is_active,
        updated_at=row.updated_at,
    )
