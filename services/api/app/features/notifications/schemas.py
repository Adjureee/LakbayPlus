from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, Field


NotificationEventType = Literal[
    "trip_member_added",
    "trip_invitation",
    "trip_invitation_accepted",
    "trip_invitation_declined",
    "task_assigned",
    "task_updated",
    "expense_created",
    "expense_updated",
    "expense_voided",
    "trip_updated",
    "trip_route_updated",
    "friend_request",
    "friend_request_accepted",
    "ai_itinerary_ready",
    "ai_chat_ready",
]
NotificationEntityType = Literal[
    "trip",
    "trip_member",
    "trip_task",
    "trip_expense",
    "trip_route",
    "friendship",
    "ai_run",
]
NotificationStatus = Literal["active", "deleted"]


class NotificationCreate(BaseModel):
    recipient_user_id: int = Field(ge=1)
    actor_user_id: int | None = Field(default=None, ge=1)
    trip_id: int | None = Field(default=None, ge=1)
    event_type: NotificationEventType
    title: str = Field(min_length=1, max_length=255)
    message: str = Field(min_length=1, max_length=1000)
    entity_type: NotificationEntityType | None = None
    entity_id: int | None = Field(default=None, ge=1)
    metadata: dict[str, Any] = Field(default_factory=dict)


class NotificationResponse(BaseModel):
    notification_id: int
    recipient_user_id: int
    actor_user_id: int | None
    actor_full_name: str | None
    trip_id: int | None
    trip_title: str | None
    event_type: NotificationEventType
    title: str
    message: str
    entity_type: NotificationEntityType | None
    entity_id: int | None
    metadata: dict[str, Any]
    is_read: bool
    read_at: datetime | None
    status: NotificationStatus
    created_at: datetime
    updated_at: datetime


class NotificationUnreadCountResponse(BaseModel):
    user_id: int
    unread_count: int


class NotificationReadAllResponse(BaseModel):
    updated_count: int
    unread_count: int


DevicePlatform = Literal["android", "ios", "web"]


class DeviceTokenRegisterRequest(BaseModel):
    device_token: str = Field(min_length=8, max_length=512)
    platform: DevicePlatform = "android"


class DeviceTokenResponse(BaseModel):
    device_token_id: int
    user_id: int
    platform: DevicePlatform
    device_token: str
    is_active: bool
    updated_at: datetime

