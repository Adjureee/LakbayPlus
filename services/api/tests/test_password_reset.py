import re

import pytest

from app.core.config import get_settings
from app.integrations.email.client import (
    EmailMessage,
    EmailNotConfiguredError,
    get_email_client,
)

REQUEST = "/api/v1/auth/password-reset/request"
CONFIRM = "/api/v1/auth/password-reset/confirm"
EMAIL = "juan@example.com"


class FakeEmailClient:
    def __init__(self) -> None:
        self.sent: list[EmailMessage] = []

    async def send(self, message: EmailMessage) -> None:
        self.sent.append(message)

    def last_code(self) -> str:
        match = re.search(r"\b(\d{6})\b", self.sent[-1].text)
        assert match is not None
        return match.group(1)


class BrokenEmailClient:
    async def send(self, message: EmailMessage) -> None:
        raise EmailNotConfiguredError("nope")


@pytest.fixture
def mailbox(client) -> FakeEmailClient:
    fake = FakeEmailClient()
    client.app.dependency_overrides[get_email_client] = lambda: fake
    return fake


def _register(client, email: str = EMAIL) -> dict:
    response = client.post(
        "/api/v1/auth/register",
        json={
            "full_name": "Juan Traveler",
            "email": email,
            "password": "oldpassword1",
            "confirm_password": "oldpassword1",
        },
    )
    assert response.status_code == 201
    return response.json()


def _confirm(client, code: str, password: str = "newpassword1", email: str = EMAIL):
    return client.post(
        CONFIRM,
        json={
            "email": email,
            "code": code,
            "new_password": password,
            "confirm_password": password,
        },
    )


def _login(client, password: str):
    return client.post("/api/v1/auth/login", json={"email": EMAIL, "password": password})


def _allow_immediate_resend(monkeypatch) -> None:
    monkeypatch.setenv("PASSWORD_RESET_RESEND_SECONDS", "0")
    get_settings.cache_clear()


def test_valid_code_changes_the_password(client, mailbox) -> None:
    _register(client)

    assert client.post(REQUEST, json={"email": EMAIL}).status_code == 200
    assert len(mailbox.sent) == 1
    assert mailbox.sent[0].to == EMAIL

    response = _confirm(client, mailbox.last_code())

    assert response.status_code == 200
    assert _login(client, "oldpassword1").status_code == 401
    assert _login(client, "newpassword1").status_code == 200


def test_email_match_ignores_case_and_spaces(client, mailbox) -> None:
    _register(client)

    client.post(REQUEST, json={"email": "  JUAN@Example.com "})

    assert len(mailbox.sent) == 1
    assert _confirm(client, mailbox.last_code(), email="JUAN@example.com").status_code == 200


def test_unknown_email_gets_the_same_answer_and_no_email(client, mailbox) -> None:
    known = _register(client)
    assert known["user"]["email"] == EMAIL

    known_answer = client.post(REQUEST, json={"email": EMAIL})
    unknown_answer = client.post(REQUEST, json={"email": "nobody@example.com"})

    assert unknown_answer.status_code == known_answer.status_code == 200
    assert unknown_answer.json() == known_answer.json()
    assert [m.to for m in mailbox.sent] == [EMAIL]


def test_wrong_code_is_refused_and_old_password_still_works(client, mailbox) -> None:
    _register(client)
    client.post(REQUEST, json={"email": EMAIL})
    wrong = "000000" if mailbox.last_code() != "000000" else "111111"

    response = _confirm(client, wrong)

    assert response.status_code == 400
    assert response.json()["error"]["code"] == "invalid_reset_code"
    assert _login(client, "oldpassword1").status_code == 200


def test_code_locks_after_too_many_wrong_attempts(client, mailbox) -> None:
    _register(client)
    client.post(REQUEST, json={"email": EMAIL})
    right = mailbox.last_code()
    wrong = "000000" if right != "000000" else "111111"

    for _ in range(get_settings().password_reset_max_attempts):
        assert _confirm(client, wrong).status_code == 400

    # The right code no longer works once the attempts are used up.
    response = _confirm(client, right)
    assert response.status_code == 400
    assert response.json()["error"]["code"] == "invalid_reset_code"
    assert _login(client, "newpassword1").status_code == 401


def test_code_works_only_once(client, mailbox) -> None:
    _register(client)
    client.post(REQUEST, json={"email": EMAIL})
    code = mailbox.last_code()

    assert _confirm(client, code).status_code == 200
    assert _confirm(client, code, password="another-pass1").status_code == 400
    assert _login(client, "newpassword1").status_code == 200


def test_expired_code_is_refused(client, mailbox, monkeypatch) -> None:
    monkeypatch.setenv("PASSWORD_RESET_CODE_EXPIRE_MINUTES", "0")
    get_settings.cache_clear()
    _register(client)
    client.post(REQUEST, json={"email": EMAIL})

    response = _confirm(client, mailbox.last_code())

    assert response.status_code == 400
    assert response.json()["error"]["code"] == "invalid_reset_code"
    assert _login(client, "oldpassword1").status_code == 200


def test_new_request_replaces_the_older_code(client, mailbox, monkeypatch) -> None:
    _allow_immediate_resend(monkeypatch)
    _register(client)
    client.post(REQUEST, json={"email": EMAIL})
    first = mailbox.last_code()
    client.post(REQUEST, json={"email": EMAIL})
    second = mailbox.last_code()
    assert len(mailbox.sent) == 2

    if first != second:
        assert _confirm(client, first).status_code == 400
    assert _confirm(client, second).status_code == 200


def test_asking_again_inside_the_wait_sends_nothing(client, mailbox) -> None:
    _register(client)

    first = client.post(REQUEST, json={"email": EMAIL})
    second = client.post(REQUEST, json={"email": EMAIL})

    assert first.status_code == second.status_code == 200
    assert first.json() == second.json()
    assert len(mailbox.sent) == 1


def test_hourly_limit_stops_more_emails(client, mailbox, monkeypatch) -> None:
    _allow_immediate_resend(monkeypatch)
    _register(client)
    limit = get_settings().password_reset_hourly_limit

    for _ in range(limit + 3):
        assert client.post(REQUEST, json={"email": EMAIL}).status_code == 200

    assert len(mailbox.sent) == limit


def test_reset_signs_out_every_session(client, mailbox) -> None:
    registered = _register(client)
    old_refresh = registered["tokens"]["refresh_token"]
    client.post(REQUEST, json={"email": EMAIL})

    assert _confirm(client, mailbox.last_code()).status_code == 200

    response = client.post("/api/v1/auth/refresh", json={"refresh_token": old_refresh})
    assert response.status_code == 401


def test_confirm_needs_matching_passwords_and_a_six_digit_code(client, mailbox) -> None:
    _register(client)
    client.post(REQUEST, json={"email": EMAIL})

    mismatch = client.post(
        CONFIRM,
        json={
            "email": EMAIL,
            "code": mailbox.last_code(),
            "new_password": "newpassword1",
            "confirm_password": "different-pass1",
        },
    )
    short_code = _confirm(client, "123")

    assert mismatch.status_code == 422
    assert short_code.status_code == 422


def test_confirm_for_unknown_email_looks_like_a_wrong_code(client, mailbox) -> None:
    response = _confirm(client, "123456", email="nobody@example.com")

    assert response.status_code == 400
    assert response.json()["error"]["code"] == "invalid_reset_code"


def test_inactive_account_gets_no_code(client, mailbox, monkeypatch) -> None:
    import asyncio

    from sqlalchemy import update

    from app.features.users.models import User

    _register(client)

    # Deactivate through the same session factory the API uses.
    from app.db.session import get_db_session

    override = client.app.dependency_overrides[get_db_session]

    async def deactivate() -> None:
        agen = override()
        session = await agen.__anext__()
        await session.execute(update(User).where(User.email == EMAIL).values(is_active=False))
        await session.commit()
        await agen.aclose()

    asyncio.run(deactivate())

    assert client.post(REQUEST, json={"email": EMAIL}).status_code == 200
    assert mailbox.sent == []


def test_missing_email_provider_is_reported(client) -> None:
    client.app.dependency_overrides[get_email_client] = lambda: BrokenEmailClient()
    _register(client)

    response = client.post(REQUEST, json={"email": EMAIL})

    assert response.status_code == 503
    assert response.json()["error"]["code"] == "email_not_configured"


def test_local_environment_logs_the_email_instead_of_sending(monkeypatch) -> None:
    from app.integrations.email.client import LoggingEmailClient

    monkeypatch.setenv("APP_ENV", "local")
    monkeypatch.setenv("JWT_SECRET_KEY", "test-secret-key")
    monkeypatch.setenv("RESEND_API_KEY", "")
    get_settings.cache_clear()

    assert isinstance(get_email_client(), LoggingEmailClient)
    get_settings.cache_clear()
