import json

import pytest

from app.features.ai.grounding import (
    FIGURE_NOTE,
    NO_DATA_ANSWER,
    card_figures_text,
    clock_times,
    facts_text,
    ground_figures,
)
from app.integrations.groq.client import get_groq_client
from tests.test_phase5_ai_itineraries import (
    FakeGroqClient,
    admin_headers,
    configure_ai,
    create_destination,
    user_headers,
)


def test_the_dahican_answer_loses_every_figure_the_record_does_not_hold():
    """Live case: a route time, distance, fare and surf hours the catalog never gave."""
    reply = (
        "From Mati City center, take a tricycle heading south; it is about 6 km and takes "
        "15‑20 minutes (≈₱150‑₱200 for a tricycle). "
        "Parking is available at the entrance.\n\n"
        "Tip: Visit early morning (7‑9 am) during the dry season for the best surf."
    )
    text, dropped = ground_figures(reply, "Dahican Surf Resort operating hours 24/7")
    assert dropped == 2
    assert "6 km" not in text and "₱150" not in text and "7‑9 am" not in text
    assert "Parking is available at the entrance." in text
    assert text.endswith(FIGURE_NOTE)


def test_figures_that_the_facts_hold_stay():
    support = "Ferry from Davao City Wharf 20-40 minutes price 150.00 entrance fee PHP 160 per person"
    reply = "The ferry takes 20-40 minutes for ₱150. Entry is ₱160 per person."
    text, dropped = ground_figures(reply, support)
    assert dropped == 0 and text == reply


def test_opening_hours_match_whatever_format_the_record_uses():
    reply = "It is open from 6:00 AM to 5:00 PM daily."
    assert ground_figures(reply, "Mo-Su 06:00-17:00")[1] == 0
    assert ground_figures(reply, "Mo-Su 07:00-17:00")[1] == 1


@pytest.mark.parametrize(
    ("reply", "support", "dropped"),
    [
        ("It takes 1 hour.", "duration 60 minutes", 0),
        ("It takes 90 minutes.", "duration 1.5 hours", 0),
        ("It takes 2 hours.", "duration 60", 1),
        ("Budget is ₱1,000.", "budget 1000", 0),
        ("Budget is ₱1,000.", "budget 600", 1),
        ("That is 150 pesos.", "price 150.00", 0),
        ("That is 5 km away.", "5", 0),
        ("That is 6.5 km away.", "5", 1),
        # Live case: hyphenated forms slipped through at first.
        ("Take a quick 15-to-20-minute tricycle ride.", "", 1),
        ("Take a quick 15-to-20-minute tricycle ride.", "duration 15 20", 0),
        ("It is a 6-km ride.", "", 1),
        ("It takes 2-3 hours.", "", 1),
    ],
)
def test_units_and_conversions(reply, support, dropped):
    assert ground_figures(reply, support)[1] == dropped


def test_counts_and_unitless_numbers_are_left_alone():
    reply = "Lakbay lists 4 museums and 2 waterfalls. You have 3 stops."
    assert ground_figures(reply, "")[0] == reply


def test_a_reply_that_is_all_unsupported_says_what_is_unknown():
    text, dropped = ground_figures("It costs ₱999.", "")
    assert dropped == 1 and text == NO_DATA_ANSWER


def test_only_a_follow_up_question_left_gets_the_plain_answer_first():
    text, dropped = ground_figures(
        "It takes 15 minutes. What kind of places do you enjoy?", "",
    )
    assert dropped == 1
    assert text == f"{NO_DATA_ANSWER}\n\nWhat kind of places do you enjoy?"


def test_the_note_is_added_once_and_paragraphs_survive():
    reply = f"First paragraph.\n\nIt costs ₱999. It takes 45 minutes.\n\n{FIGURE_NOTE}"
    text, dropped = ground_figures(reply, "")
    assert dropped == 2 and text.count(FIGURE_NOTE) == 1
    assert text.startswith("First paragraph.")


def test_clock_times_cover_ranges_and_24_hour_text():
    assert clock_times("7-9 am") == {"07:00", "09:00"}
    assert clock_times("10:00 AM - 5:00 PM") == {"10:00", "17:00"}
    assert clock_times("Mo-Su 06:00-17:00") == {"06:00", "17:00"}


def test_record_ids_never_count_as_support():
    records = [{"facts": {"destination_id": 42, "transportation_id": 7, "price": "150.00",
                          "lat": 7.3, "name": "Plaza"}}]
    text = facts_text(records)
    assert "150.00" in text and "42" not in text and "7.3" not in text
    assert ground_figures("It takes 42 minutes.", text)[1] == 1


def test_card_figures_are_support():
    class Card:
        def model_dump(self, mode="json"):
            return {"travel_minutes": 34, "estimated_cost": "300.00", "destination_id": 9,
                    "name": "Park", "matched_fields": ["category"]}

    text = card_figures_text([Card()])
    assert "34" in text and "300.00" in text and "9" not in text.split()


def _chat(client, message, model_reply, state=None, use_rag=True):
    client.app.dependency_overrides[get_groq_client] = lambda: FakeGroqClient([model_reply])
    response = client.post(
        "/api/v1/ai/chat",
        headers=user_headers(client),
        json={"message": message, "use_rag": use_rag,
              "planning_state": state or {"origin": {"label": "Davao City"}}},
    )
    assert response.status_code == 200, response.text
    return response.json()


def test_the_chat_removes_invented_figures_and_says_so(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    create_destination(client, headers=admin_headers(client), name="Dahican Surf Resort")
    reply = json.dumps({
        "chat_response": "Take a tricycle, about 6 km and 15 minutes for ₱150. "
                         "The road is paved.",
        "state_updates": {}, "intent": "logistics",
    })

    body = _chat(client, "How do I get to Dahican Surf Resort?", reply)

    assert "6 km" not in body["chat_response"]
    assert "₱150" not in body["chat_response"]
    assert "The road is paved." in body["chat_response"]
    assert FIGURE_NOTE in body["chat_response"]


def test_the_chat_keeps_figures_the_catalog_gave(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    create_destination(
        client, headers=admin_headers(client), name="Dahican Surf Resort",
        entrance_fee="PHP 160 per person", operating_hours="Mo-Su 06:00-17:00",
    )
    reply = json.dumps({
        "chat_response": "Entry is ₱160 per person and it opens 6:00 AM to 5:00 PM.",
        "state_updates": {}, "intent": "question",
    })

    body = _chat(client, "How much is Dahican Surf Resort and when is it open?", reply)

    assert body["chat_response"] == "Entry is ₱160 per person and it opens 6:00 AM to 5:00 PM."


def test_a_stray_top_level_key_does_not_spoil_a_good_answer(client, monkeypatch) -> None:
    """Live case: the model added "tag": "" and a good answer was thrown away."""
    configure_ai(monkeypatch)
    reply = json.dumps({
        "chat_response": "Samal is a short boat ride away.",
        "state_updates": {}, "intent": "question", "tag": "",
    })
    body = _chat(client, "Is Samal close?", reply, use_rag=False)
    assert body["chat_response"] == "Samal is a short boat ride away."
    assert body["planning"]["update_status"] == "no_changes"


def test_a_stray_key_never_smuggles_in_a_state_change(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    reply = json.dumps({
        "chat_response": "Done.", "state_updates": {"day_count": 2},
        "intent": "question", "destination_ids": [1],
    })
    body = _chat(client, "Is Samal close?", reply, use_rag=False)
    assert "destination_ids" not in body["planning"]["state_updates"]


def test_the_travelers_own_budget_is_not_flagged(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    reply = json.dumps({
        "chat_response": "Got it, your budget is ₱600.",
        "state_updates": {"total_budget": 600}, "intent": "plan_trip",
    })
    body = _chat(client, "600", reply, use_rag=False)
    assert "₱600" in body["chat_response"]


def test_planning_chat_preserves_picked_destination_fees_hours_and_preview_totals(
    client, monkeypatch,
) -> None:
    configure_ai(monkeypatch)
    admin = admin_headers(client)
    eden = create_destination(
        client,
        headers=admin,
        name="Eden Nature Park",
        district="Toril",
        lat=7.0321,
        lng=125.4391,
        entrance_fee="PHP 350",
        overnight_fee="₱1,200",
        estimated_cost="650.00",
        operating_hours="8:00 AM - 5:00 PM",
    )
    eagle = create_destination(
        client,
        headers=admin,
        name="Philippine Eagle Center",
        district="Calinan",
        lat=7.1890,
        lng=125.4150,
        entrance_fee="PHP 150",
        estimated_cost="400.00",
        operating_hours="8:00 AM - 4:00 PM",
    )
    state = {
        "origin": {"label": "Davao City", "lat": 7.0731, "lng": 125.6128},
        "destination_ids": [eden["destination_id"], eagle["destination_id"]],
        "day_count": 2,
        "night_count": 1,
        "traveler_count": 1,
        "total_budget": 5000,
        "return_to_origin": False,
        "selected_transport_option_ids": ["mode:personal_vehicle"],
        "route_preferences": {"optimize_order": False},
    }
    headers = user_headers(client)
    preview_resp = client.post(
        "/api/v1/planning/preview",
        headers=headers,
        json={"input_revision": 0, "state": state},
    )
    assert preview_resp.status_code == 200, preview_resp.text
    preview_data = preview_resp.json()
    summary = preview_data["route"]["summary"]
    assert summary is not None
    total_km = summary["total_distance_km"]
    total_mins = summary["total_duration_minutes"]
    subtotal = preview_data["budget"]["priced_subtotal"]

    reply = json.dumps({
        "chat_response": (
            f"Eden Nature Park charges ₱350 entrance (₱1,200 overnight, ~₱650 est.) "
            f"and is open 8:00 AM to 5:00 PM. "
            f"Philippine Eagle Center opens 8:00 AM to 4:00 PM with ₱150 entry. "
            f"Your {total_km} km route takes {total_mins} minutes with a ₱{subtotal} catalog subtotal."
        ),
        "state_updates": {},
        "intent": "plan_trip",
    })
    fake = FakeGroqClient([reply])
    client.app.dependency_overrides[get_groq_client] = lambda: fake
    resp = client.post(
        "/api/v1/ai/chat",
        headers=headers,
        json={"message": "Show fees, hours and route time for my chosen places", "planning_state": state},
    )
    assert resp.status_code == 200, resp.text
    body = resp.json()
    text = body["chat_response"]
    assert FIGURE_NOTE not in text
    assert NO_DATA_ANSWER not in text
    assert "₱350" in text
    assert "₱1,200" in text
    assert "₱650" in text
    assert "8:00 AM to 5:00 PM" in text
    assert f"{total_km} km" in text
    assert f"{total_mins} minutes" in text

    sent_payload = json.loads(fake.calls[0]["messages"][-1]["content"])
    picked_by_id = {item["destination_id"]: item for item in sent_payload["picked_places"]}
    assert picked_by_id[eden["destination_id"]]["entrance_fee"] == "PHP 350"
    assert picked_by_id[eden["destination_id"]]["overnight_fee"] == "₱1,200"
    assert picked_by_id[eden["destination_id"]]["operating_hours"] == "8:00 AM - 5:00 PM"


def test_planning_chat_still_drops_unconfirmed_price_for_picked_place(
    client, monkeypatch,
) -> None:
    configure_ai(monkeypatch)
    eden = create_destination(
        client,
        headers=admin_headers(client),
        name="Eden Nature Park",
        lat=7.0321,
        lng=125.4391,
        entrance_fee="PHP 350",
        estimated_cost="650.00",
        operating_hours="8:00 AM - 5:00 PM",
    )
    state = {
        "origin": {"label": "Davao City", "lat": 7.0731, "lng": 125.6128},
        "destination_ids": [eden["destination_id"]],
        "day_count": 1,
        "traveler_count": 1,
    }
    reply = json.dumps({
        "chat_response": "Eden Nature Park costs ₱9,999 per person. Bring water.",
        "state_updates": {},
        "intent": "question",
    })
    body = _chat(client, "How much is Eden Nature Park?", reply, state=state)
    assert "₱9,999" not in body["chat_response"]
    assert "Bring water." in body["chat_response"]
    assert FIGURE_NOTE in body["chat_response"]
