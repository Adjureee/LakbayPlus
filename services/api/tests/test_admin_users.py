def _register(client, *, name: str, email: str, admin: bool = False) -> dict:
    path = "/api/v1/auth/register/admin" if admin else "/api/v1/auth/register"
    data = {
        "full_name": name,
        "email": email,
        "password": "password123",
        "confirm_password": "password123",
    }
    if admin:
        data["admin_registration_code"] = "admin-test-code"
    response = client.post(path, json=data)
    assert response.status_code == 201
    return response.json()


def test_admin_directory_counts_accounts_and_distinct_valid_sessions(client) -> None:
    admin = _register(client, name="Admin User", email="admin@example.com", admin=True)
    traveler = _register(client, name="Ana Traveler", email="ana@example.com")
    other = _register(client, name="Ben Traveler", email="ben@example.com")
    admin_headers = {"Authorization": f"Bearer {admin['tokens']['access_token']}"}
    traveler_headers = {"Authorization": f"Bearer {traveler['tokens']['access_token']}"}

    assert client.get("/api/v1/admin/users").status_code == 401
    assert client.get("/api/v1/admin/users", headers=traveler_headers).status_code == 403
    assert client.post(
        "/api/v1/auth/logout",
        headers={"Authorization": f"Bearer {other['tokens']['access_token']}"},
        json={"refresh_token": other["tokens"]["refresh_token"]},
    ).status_code == 200
    assert client.post(
        "/api/v1/auth/login",
        json={"email": "ana@example.com", "password": "password123"},
    ).status_code == 200

    response = client.get("/api/v1/admin/users", headers=admin_headers)
    assert response.status_code == 200
    body = response.json()
    assert body["total_users"] == 3
    assert body["matching_users"] == 3
    assert body["signed_in_users"] == 2  # Ana's two sessions count once.
    by_email = {item["email"]: item for item in body["items"]}
    assert by_email["ana@example.com"]["has_active_session"] is True
    assert by_email["ben@example.com"]["has_active_session"] is False
    assert "password_hash" not in by_email["ana@example.com"]

    filtered = client.get(
        "/api/v1/admin/users?search=ana&limit=1&offset=0", headers=admin_headers
    )
    assert filtered.status_code == 200
    assert filtered.json()["matching_users"] == 1
    assert filtered.json()["total_users"] == 3
    assert [item["email"] for item in filtered.json()["items"]] == [
        "ana@example.com"
    ]

    # Admin cannot deactivate themselves.
    self_patch = client.patch(
        f"/api/v1/admin/users/{admin['user']['user_id']}",
        headers=admin_headers,
        json={"is_active": False},
    )
    assert self_patch.status_code == 400
    assert self_patch.json()["error"]["code"] == "cannot_deactivate_self"

    # Admin can deactivate a traveler (revoking active session) and reactivate them.
    ana_id = traveler["user"]["user_id"]
    deactivated = client.patch(
        f"/api/v1/admin/users/{ana_id}",
        headers=admin_headers,
        json={"is_active": False},
    )
    assert deactivated.status_code == 200
    assert deactivated.json()["is_active"] is False
    assert deactivated.json()["has_active_session"] is False

    reactivated = client.patch(
        f"/api/v1/admin/users/{ana_id}",
        headers=admin_headers,
        json={"is_active": True},
    )
    assert reactivated.status_code == 200
    assert reactivated.json()["is_active"] is True

    # Non-admin or unauthenticated callers cannot delete users.
    assert client.delete(f"/api/v1/admin/users/{ana_id}").status_code == 401
    assert (
        client.delete(
            f"/api/v1/admin/users/{other['user']['user_id']}",
            headers=traveler_headers,
        ).status_code
        == 403
    )

    # Admin cannot delete themselves.
    self_delete = client.delete(
        f"/api/v1/admin/users/{admin['user']['user_id']}",
        headers=admin_headers,
    )
    assert self_delete.status_code == 400
    assert self_delete.json()["error"]["code"] == "cannot_delete_self"

    # Deleting a missing user returns 404.
    missing_delete = client.delete("/api/v1/admin/users/999999", headers=admin_headers)
    assert missing_delete.status_code == 404
    assert missing_delete.json()["error"]["code"] == "user_not_found"

    # Admin can delete a traveler account.
    deleted = client.delete(
        f"/api/v1/admin/users/{other['user']['user_id']}",
        headers=admin_headers,
    )
    assert deleted.status_code == 204
    after = client.get("/api/v1/admin/users", headers=admin_headers)
    assert after.status_code == 200
    assert after.json()["total_users"] == 2
    assert "ben@example.com" not in {item["email"] for item in after.json()["items"]}
    assert (
        client.post(
            "/api/v1/auth/login",
            json={"email": "ben@example.com", "password": "password123"},
        ).status_code
        == 401
    )
