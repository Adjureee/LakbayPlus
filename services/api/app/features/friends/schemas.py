from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field, model_validator

FriendshipStatus = Literal[
    "none",
    "outgoing_pending",
    "incoming_pending",
    "friends",
]
RequestDirection = Literal["incoming", "outgoing", "all"]


class FriendRequestCreate(BaseModel):
    target_user_id: int | None = Field(default=None, ge=1)
    username: str | None = Field(default=None, min_length=2, max_length=40)

    @model_validator(mode="after")
    def validate_target(self) -> "FriendRequestCreate":
        if (self.target_user_id is None) == (self.username is None):
            raise ValueError("Provide either target_user_id or username, not both.")
        return self


class FriendUserSummary(BaseModel):
    """Email-free summary of a traveler for friend lists and mutuals."""

    user_id: int
    full_name: str
    username: str | None = None
    avatar_url: str | None = None
    cover_url: str | None = None
    headline: str | None = None
    location: str | None = None


class FriendListItem(FriendUserSummary):
    friendship_id: int
    mutual_friends_count: int = 0
    shared_trips_count: int = 0
    friends_since: datetime | None = None


class FriendRequestItem(BaseModel):
    friendship_id: int
    direction: Literal["incoming", "outgoing"]
    other_user: FriendUserSummary
    mutual_friends_count: int = 0
    created_at: datetime


class FriendSearchResult(BaseModel):
    user_id: int
    username: str
    full_name: str
    avatar_url: str | None = None
    headline: str | None = None
    location: str | None = None
    friendship_status: FriendshipStatus
    friendship_id: int | None = None
    mutual_friends_count: int = 0


class TravelerPublicProfile(BaseModel):
    """Facebook-style traveler profile card (never exposes email)."""

    user_id: int
    full_name: str
    username: str | None = None
    avatar_url: str | None = None
    cover_url: str | None = None
    headline: str | None = None
    location: str | None = None
    friendship_status: FriendshipStatus
    friendship_id: int | None = None
    friends_count: int = 0
    mutual_friends_count: int = 0
    shared_trips_count: int = 0
