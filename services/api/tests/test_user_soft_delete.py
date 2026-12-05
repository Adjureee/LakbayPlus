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


def test_user_can_soft_delete_own_account(client) -> None:
    admin = _register(client, name="Admin User", email="admin@example.com", admin=True)
    traveler = _register(client, name="Maya Cruz", email="maya@example.com")
    traveler_id = traveler["user"]["user_id"]
    traveler_headers = {"Authorization": f"Bearer {traveler['tokens']['access_token']}"}
    admin_headers = {"Authorization": f"Bearer {admin['tokens']['access_token']}"}

    # Add profile metadata before deleting so we verify PII is scrubbed.
    patch_resp = client.patch(
        "/api/v1/users/me",
        headers=traveler_headers,
        json={"username": "mayacruz", "headline": "Davao explorer", "location": "Davao City"},
    )
    assert patch_resp.status_code == 200

    delete_resp = client.delete("/api/v1/users/me", headers=traveler_headers)
    assert delete_resp.status_code == 204

    # Access token, refresh token, and old login credentials are all rejected.
    assert client.get("/api/v1/users/me", headers=traveler_headers).status_code == 401
    assert client.post(
        "/api/v1/auth/refresh",
        json={"refresh_token": traveler["tokens"]["refresh_token"]},
    ).status_code == 401
    assert client.post(
        "/api/v1/auth/login",
        json={"email": "maya@example.com", "password": "password123"},
    ).status_code == 401

    # Soft-deleted row stays in the database with anonymized PII and inactive status.
    directory = client.get("/api/v1/admin/users", headers=admin_headers)
    assert directory.status_code == 200
    items = {item["user_id"]: item for item in directory.json()["items"]}
    deleted_row = items[traveler_id]
    assert deleted_row["is_active"] is False
    assert deleted_row["has_active_session"] is False
    assert deleted_row["full_name"] == "Deleted User"
    assert deleted_row["email"] == f"deleted+{traveler_id}@deleted.lakbay.app"

    # Re-registering with the freed email creates a fresh account.
    reregister = client.post(
        "/api/v1/auth/register",
        json={
            "full_name": "Maya Cruz",
            "email": "maya@example.com",
            "password": "password123",
            "confirm_password": "password123",
        },
    )
    assert reregister.status_code == 201
    assert reregister.json()["user"]["user_id"] != traveler_id


def test_admin_cannot_soft_delete_own_account(client) -> None:
    admin = _register(client, name="Admin User", email="admin2@example.com", admin=True)
    admin_headers = {"Authorization": f"Bearer {admin['tokens']['access_token']}"}

    response = client.delete("/api/v1/users/me", headers=admin_headers)
    assert response.status_code == 400
    assert response.json()["error"]["code"] == "cannot_delete_self"
