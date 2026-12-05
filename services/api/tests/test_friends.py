"""Tests for Facebook-style Friends system, mutual friends, public profile cards, and notifications."""

from tests.test_phase7_trips import user_headers


def _register_user(client, *, full_name: str, email: str) -> tuple[dict[str, str], int, str]:
    res = client.post(
        "/api/v1/auth/register",
        json={
            "full_name": full_name,
            "email": email,
            "password": "password123",
            "confirm_password": "password123",
        },
    )
    assert res.status_code == 201, res.text
    body = res.json()
    token = body["tokens"]["access_token"]
    me = client.get("/api/v1/users/me", headers={"Authorization": f"Bearer {token}"}).json()
    return {"Authorization": f"Bearer {token}"}, me["user_id"], me["username"]


def test_friend_request_lifecycle_mutual_friends_profile_and_notifications(client) -> None:
    alice_h, alice_id, alice_username = _register_user(
        client, full_name="Alice Reyes", email="alice-friend@example.com",
    )
    bob_h, bob_id, bob_username = _register_user(
        client, full_name="Bob Santos", email="bob-friend@example.com",
    )
    carol_h, carol_id, carol_username = _register_user(
        client, full_name="Carol Cruz", email="carol-friend@example.com",
    )

    # Update headline & location on Bob's profile.
    upd = client.patch(
        "/api/v1/users/me",
        headers=bob_h,
        json={"headline": "Davao café hunter", "location": "Panabo City"},
    )
    assert upd.status_code == 200, upd.text
    assert upd.json()["headline"] == "Davao café hunter"
    assert upd.json()["location"] == "Panabo City"

    # Search shows relationship state and never leaks email.
    search = client.get("/api/v1/friends/search?q=bob", headers=alice_h)
    assert search.status_code == 200
    assert len(search.json()) == 1
    assert search.json()[0]["friendship_status"] == "none"
    assert "email" not in search.json()[0]

    # Alice sends friend request to Bob by @username.
    sent = client.post(
        "/api/v1/friends/requests",
        headers=alice_h,
        json={"username": bob_username},
    )
    assert sent.status_code == 201, sent.text
    friendship_id = sent.json()["friendship_id"]
    assert sent.json()["direction"] == "outgoing"

    # Duplicate outgoing request rejected cleanly.
    dup = client.post(
        "/api/v1/friends/requests",
        headers=alice_h,
        json={"target_user_id": bob_id},
    )
    assert dup.status_code == 409

    # Bob receives notification + incoming request.
    notifs = client.get("/api/v1/notifications", headers=bob_h).json()
    assert any(
        n["event_type"] == "friend_request"
        and n["entity_type"] == "friendship"
        and n["entity_id"] == friendship_id
        for n in notifs
    )
    incoming = client.get("/api/v1/friends/requests?direction=incoming", headers=bob_h).json()
    assert len(incoming) == 1
    assert incoming[0]["other_user"]["user_id"] == alice_id

    # Bob accepts request -> Alice notified + both appear in /friends.
    accepted = client.post(
        f"/api/v1/friends/requests/{friendship_id}/accept",
        headers=bob_h,
    )
    assert accepted.status_code == 200, accepted.text
    assert accepted.json()["user_id"] == alice_id

    alice_notifs = client.get("/api/v1/notifications", headers=alice_h).json()
    assert any(n["event_type"] == "friend_request_accepted" for n in alice_notifs)

    # Connect Alice <-> Carol and Bob <-> Carol via mutual reciprocal requests (auto-accept!).
    c_to_a = client.post(
        "/api/v1/friends/requests", headers=carol_h, json={"target_user_id": alice_id},
    )
    assert c_to_a.status_code == 201
    # Alice sends request to Carol while Carol's pending incoming request exists -> auto-accepts!
    a_to_c = client.post(
        "/api/v1/friends/requests", headers=alice_h, json={"target_user_id": carol_id},
    )
    assert a_to_c.status_code == 201
    assert "friends_since" in a_to_c.json()

    # Connect Bob <-> Carol
    b_to_c = client.post(
        "/api/v1/friends/requests", headers=bob_h, json={"target_user_id": carol_id},
    )
    assert client.post(
        f"/api/v1/friends/requests/{b_to_c.json()['friendship_id']}/accept",
        headers=carol_h,
    ).status_code == 200

    # Alice & Bob share Carol as 1 mutual friend; email is strictly omitted on profile card.
    profile = client.get(f"/api/v1/users/{bob_id}/profile", headers=alice_h).json()
    assert profile["friendship_status"] == "friends"
    assert profile["mutual_friends_count"] == 1
    assert profile["friends_count"] == 2
    assert profile["headline"] == "Davao café hunter"
    assert "email" not in profile

    mutual = client.get(f"/api/v1/friends/{bob_id}/mutual", headers=alice_h).json()
    assert [u["user_id"] for u in mutual] == [carol_id]

    # Unfriend works cleanly.
    unfriend = client.delete(f"/api/v1/friends/{bob_id}", headers=alice_h)
    assert unfriend.status_code == 204
    friends_after = client.get("/api/v1/friends", headers=alice_h).json()
    assert [f["user_id"] for f in friends_after] == [carol_id]


def test_friend_request_decline_cancel_and_re_request(client) -> None:
    d_h, d_id, _ = _register_user(client, full_name="Dan Lee", email="dan-f@example.com")
    e_h, e_id, _ = _register_user(client, full_name="Eva Tan", email="eva-f@example.com")

    req = client.post("/api/v1/friends/requests", headers=d_h, json={"target_user_id": e_id})
    fid = req.json()["friendship_id"]
    assert client.delete(f"/api/v1/friends/requests/{fid}", headers=d_h).status_code == 204

    req2 = client.post("/api/v1/friends/requests", headers=d_h, json={"target_user_id": e_id})
    fid2 = req2.json()["friendship_id"]
    assert client.post(f"/api/v1/friends/requests/{fid2}/decline", headers=e_h).status_code == 204

    # Re-sending after decline works cleanly.
    req3 = client.post("/api/v1/friends/requests", headers=e_h, json={"target_user_id": d_id})
    assert req3.status_code == 201
    assert client.get("/api/v1/friends/requests?direction=incoming", headers=d_h).json()[0]["other_user"]["user_id"] == e_id
