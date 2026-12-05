"""Sends transactional email through Resend.

Local development and tests log the message instead of sending it. Anywhere else
without a configured key the client refuses, so the API never claims to have sent
a code it did not send.
"""

import logging
from dataclasses import dataclass
from typing import Protocol

import httpx

from app.core.config import get_settings

logger = logging.getLogger("app.email")

RESEND_URL = "https://api.resend.com/emails"


class EmailClientError(Exception):
    """The email could not be sent."""


class EmailNotConfiguredError(EmailClientError):
    """No email provider is configured for this environment."""


@dataclass(frozen=True)
class EmailMessage:
    to: str
    subject: str
    text: str


class EmailClient(Protocol):
    async def send(self, message: EmailMessage) -> None: ...


class ResendEmailClient:
    def __init__(self, *, api_key: str, sender: str, timeout: float = 10.0) -> None:
        self._api_key = api_key
        self._sender = sender
        self._timeout = timeout

    async def send(self, message: EmailMessage) -> None:
        try:
            async with httpx.AsyncClient(timeout=self._timeout) as client:
                response = await client.post(
                    RESEND_URL,
                    headers={"Authorization": f"Bearer {self._api_key}"},
                    json={
                        "from": self._sender,
                        "to": [message.to],
                        "subject": message.subject,
                        "text": message.text,
                    },
                )
        except httpx.HTTPError as exc:
            raise EmailClientError("Email provider is unreachable.") from exc
        if response.status_code >= 300:
            raise EmailClientError(
                f"Email provider answered {response.status_code}.",
            )


class LoggingEmailClient:
    """Local development: shows the message in the server log."""

    async def send(self, message: EmailMessage) -> None:
        logger.info("email to=%s subject=%s\n%s", message.to, message.subject, message.text)


class UnconfiguredEmailClient:
    async def send(self, message: EmailMessage) -> None:
        raise EmailNotConfiguredError("No email provider is configured.")


def get_email_client() -> EmailClient:
    settings = get_settings()
    if settings.resend_api_key and settings.email_from:
        return ResendEmailClient(
            api_key=settings.resend_api_key,
            sender=settings.email_from,
        )
    if settings.app_env == "local":
        return LoggingEmailClient()
    return UnconfiguredEmailClient()
