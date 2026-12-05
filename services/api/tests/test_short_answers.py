"""Short answers read beside the question they answer, and the new trip-state fields."""

import json
from datetime import date, time
from decimal import Decimal

import pytest
from pydantic import ValidationError

from app.features.ai import router as ai_router_module
from app.features.ai.schemas import AIPlanningStateUpdates
from app.core.config import get_settings
from app.features.ai.short_answers import describe, interpret_short_answer, parse_travel_date
from app.features.planning.schemas import PlanningState
from app.integrations.groq.client import get_groq_client
from tests.test_ai_phase1b_cards_origin import _ask
from tests.test_phase5_ai_itineraries import (
    FakeGroqClient,
    admin_headers,
    configure_ai,
    create_destination,
    user_headers,
)
from tests.test_planning_chat import CandidateOSRM

TODAY = date(2026, 11, 18)  # a Wednesday


def _state(**fields) -> PlanningState:
    return PlanningState.model_validate({"destination_ids": [1], **fields})


# --- the questions in the specification ---------------------------------------------


def test_just_me_is_one_traveler():
    assert interpret_short_answer("Just me", _state(), TODAY) == {"traveler_count": 1}


def test_a_bare_number_answers_the_budget_question():
    state = _state(traveler_count=1, day_count=1, night_count=0)
    assert interpret_short_answer("600", state, TODAY) == {"total_budget": Decimal("600")}
    assert interpret_short_answer("₱1,500", state, TODAY) == {"total_budget": Decimal("1500")}


def test_a_bare_number_is_not_a_budget_when_another_question_is_open():
    # The open question is the traveler count, so "600" is not saved as a budget.
    assert "total_budget" not in interpret_short_answer("600", _state(), TODAY)


def test_easy_answers_the_activity_question_only():
    state = _state(
        interests=["nature_attractions"], traveler_count=1, day_count=1, night_count=0,
        total_budget="600",
    )
    assert interpret_short_answer("Easy", state, TODAY) == {"activity_level": "easy"}
    # Nothing is being asked about activity here, so the same word saves nothing.
    assert "activity_level" not in interpret_short_answer("Easy", _state(), TODAY)


def test_day_trip_is_one_day_with_no_overnight():
    state = _state(interests=["nature_attractions"], traveler_count=1)
    assert interpret_short_answer("Day trip", state, TODAY) == {
        "day_count": 1, "night_count": 0,
    }
    # Changing a length already set is left to the model.
    state = _state(traveler_count=1, day_count=3, night_count=2)
    assert "day_count" not in interpret_short_answer("Make it a day trip", state, TODAY)


def test_make_it_1000_instead_updates_only_the_budget():
    state = _state(traveler_count=2, day_count=1, night_count=0, total_budget="600")
    assert interpret_short_answer("Make it 1000 instead", state, TODAY) == {
        "total_budget": Decimal("1000"),
    }


def test_unrelated_messages_save_nothing():
    state = _state(traveler_count=1)
    for text in ("What is the weather like?", "Show me beaches", "thanks!", ""):
        assert interpret_short_answer(text, state, TODAY) == {}


# --- dates ----------------------------------------------------------------------------


def test_tomorrow_comes_from_todays_date():
    assert parse_travel_date("tomorrow", TODAY) == date(2026, 11, 19)
    assert parse_travel_date("tomorrow", date(2026, 12, 31)) == date(2027, 1, 1)


def test_this_month_is_ambiguous_and_saves_nothing():
    state = _state(
        interests=["nature_attractions"], traveler_count=1, day_count=1, night_count=0,
        total_budget="600", activity_level="easy",
    )
    assert parse_travel_date("this month", TODAY) is None
    assert "travel_start_date" not in interpret_short_answer("This month", state, TODAY)


def test_dates_that_need_a_year_or_a_choice():
    assert parse_travel_date("dec 5", TODAY) == date(2026, 12, 5)
    assert parse_travel_date("nov 2", TODAY) == date(2027, 11, 2)  # already past: next year
    assert parse_travel_date("this friday", TODAY) == date(2026, 11, 20)
    assert parse_travel_date("next friday", TODAY) is None  # ask for the date
    assert parse_travel_date("feb 30", TODAY) is None  # no such day
    assert parse_travel_date("this weekend", TODAY) == date(2026, 11, 21)


def test_a_date_beside_another_question_is_not_taken_for_the_date_question():
    # Asked for the traveler count, "tomorrow" alone is not a travel date.
    assert "travel_start_date" not in interpret_short_answer("tomorrow", _state(), TODAY)
    assert interpret_short_answer("we leave tomorrow", _state(), TODAY) == {
        "travel_start_date": date(2026, 11, 19),
    }


def test_times_are_saved_only_when_stated():
    found = interpret_short_answer("we want to be back by 6 pm, leaving at 7:30 am", _state(), TODAY)
    assert found["return_deadline"] == time(18, 0)
    assert found["departure_time"] == time(7, 30)
    assert interpret_short_answer("the evening is fine", _state(), TODAY) == {}


def test_describe_names_what_was_saved():
    assert describe({"traveler_count": 1}) == "1 traveler"
    assert describe({"day_count": 1, "night_count": 0}) == "a day trip"
    assert describe({"total_budget": Decimal("600")}) == "a budget of ₱600"


# --- the new fields -------------------------------------------------------------------


def test_new_trip_state_fields_are_validated():
    state = PlanningState.model_validate({
        "destination_area": "Panabo", "nearby_areas_allowed": False,
        "return_label": "Davao City", "departure_time": "07:30:00",
        "return_deadline": "18:00:00", "pace": "relaxed",
        "special_needs": ["wheelchair access"], "budget_includes": ["transport", "food"],
    })
    assert state.pace == "relaxed" and state.departure_time == time(7, 30)
    with pytest.raises(ValidationError):
        PlanningState.model_validate({"pace": "frantic"})
    with pytest.raises(ValidationError):
        PlanningState.model_validate({"budget_includes": ["souvenirs"]})


def test_the_model_cannot_write_times_but_can_write_the_rest():
    ok = AIPlanningStateUpdates.model_validate({"pace": "balanced", "special_needs": ["vegan"]})
    assert ok.pace == "balanced"
    with pytest.raises(ValidationError):
        AIPlanningStateUpdates.model_validate({"special_needs": None})
    with pytest.raises(ValidationError):
        AIPlanningStateUpdates.model_validate({"departure_time": "07:00:00"})


# --- the chat uses them ---------------------------------------------------------------


def test_a_short_answer_is_saved_even_when_the_model_fails(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    monkeypatch.setattr(ai_router_module, "get_osrm_client", lambda: CandidateOSRM())

    body = _ask(client, "Just me", "this is not json at all {{", {
        "interests": ["nature_attractions"],
    })

    state = body["planning"]["preview"]["state"]
    assert state["traveler_count"] == 1
    assert body["planning"]["state_updates"]["traveler_count"] == 1
    assert body["planning"]["update_status"] == "applied"
    assert body["message"]  # the traveler still gets a reply
    assert "couldn't safely update" not in json.dumps(body)


def test_what_the_words_say_wins_over_a_wrong_model_guess(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    monkeypatch.setattr(ai_router_module, "get_osrm_client", lambda: CandidateOSRM())
    reply = json.dumps({
        "chat_response": "Got it.", "state_updates": {"traveler_count": 4},
        "intent": "plan_trip",
    })

    body = _ask(client, "Just me", reply, {"interests": ["nature_attractions"]})

    assert body["planning"]["preview"]["state"]["traveler_count"] == 1


def test_an_ambiguous_answer_changes_nothing(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    monkeypatch.setattr(ai_router_module, "get_osrm_client", lambda: CandidateOSRM())
    place = create_destination(client, headers=admin_headers(client))
    reply = json.dumps({
        "chat_response": "Which date exactly?", "state_updates": {}, "intent": "plan_trip",
    })
    state = {
        "destination_ids": [place["destination_id"]],
        "interests": ["nature_attractions"], "traveler_count": 1, "day_count": 1,
        "night_count": 0, "total_budget": "600", "activity_level": "easy",
    }

    body = _ask(client, "This month", reply, state)

    assert body["planning"]["preview"]["state"].get("travel_start_date") is None
    assert body["planning"]["state_updates"] == {}
    # The model's "Which date exactly?" is replaced by the server's own request, so a
    # reply that treats "this month" as settled can never reach the traveler.
    assert "exact day" in body["chat_response"]


def test_only_a_vague_answer_to_the_date_question_asks_again():
    from app.features.ai.short_answers import is_vague_date_answer

    state = _state(
        interests=["nature_attractions"], traveler_count=1, day_count=1, night_count=0,
        total_budget="600", activity_level="easy",
    )
    for text in ("This month", "next friday", "sometime next week", "soon"):
        assert is_vague_date_answer(text, state, TODAY), text
    for text in ("Tomorrow", "Dec 5", "How about this month?", "Show me beaches"):
        assert not is_vague_date_answer(text, state, TODAY), text
    # Not the date question: no effect.
    assert not is_vague_date_answer("This month", _state(), TODAY)


def test_a_budget_correction_updates_only_the_budget(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    monkeypatch.setattr(ai_router_module, "get_osrm_client", lambda: CandidateOSRM())
    reply = json.dumps({
        "chat_response": "Done.", "state_updates": {}, "intent": "modify_trip",
    })
    state = {
        "interests": ["nature_attractions"], "traveler_count": 2, "day_count": 1,
        "night_count": 0, "total_budget": "600",
    }

    body = _ask(client, "Make it 1000 instead", reply, state)

    saved = body["planning"]["preview"]["state"]
    assert Decimal(str(saved["total_budget"])) == Decimal("1000")
    assert saved["traveler_count"] == 2 and saved["day_count"] == 1


def test_browsing_a_town_records_it_as_the_destination_area(client, monkeypatch) -> None:
    from tests.test_ai_phase1b_cards_origin import _town_catalog

    configure_ai(monkeypatch)
    monkeypatch.setattr(ai_router_module, "get_osrm_client", lambda: CandidateOSRM())
    _town_catalog(client)
    reply = json.dumps({
        "chat_response": "Yes, Panabo has a few places.", "state_updates": {},
        "intent": "question",
    })

    body = _ask(client, "is there a place to go in panabo?", reply, {
        "origin": {"label": "New Visayas, Panabo", "lat": 7.3079, "lng": 125.6841},
        "selected_transport_option_ids": ["mode:personal_vehicle"],
    })

    assert body["planning"]["preview"]["state"]["destination_area"] == "Panabo"


def test_multi_clause_longer_answers_are_parsed_across_fields():
    msg = (
        "We are 2 adults and 1 child age 6 with a budget of 5000 pesos "
        "for 3 days, 2 nights"
    )
    found = interpret_short_answer(msg, _state(), TODAY)
    assert found == {
        "adult_count": 2,
        "child_ages": [6],
        "traveler_count": 3,
        "day_count": 3,
        "night_count": 2,
        "total_budget": Decimal("5000"),
    }


def test_adult_and_child_ages_verify_child_count_consistency():
    assert interpret_short_answer("2 adults, 2 kids ages 5 and 8", _state(), TODAY) == {
        "adult_count": 2,
        "child_ages": [5, 8],
        "traveler_count": 4,
    }
    assert interpret_short_answer("1 adult and 1 6-year-old", _state(), TODAY) == {
        "adult_count": 1,
        "child_ages": [6],
        "traveler_count": 2,
    }
    # Mismatched stated child count vs age count must not fabricate ages.
    mismatched = interpret_short_answer("2 adults and 2 kids age 6", _state(), TODAY)
    assert "child_ages" not in mismatched
    assert "adult_count" not in mismatched


def test_out_of_order_qualified_answers_work_regardless_of_asked_question():
    # Empty state asks traveler_count first, yet qualified details still parse.
    state = _state()
    assert interpret_short_answer("3 days, 2 nights", state, TODAY) == {
        "day_count": 3, "night_count": 2,
    }
    assert interpret_short_answer("2 nights, 3 days", state, TODAY) == {
        "day_count": 3, "night_count": 2,
    }
    assert interpret_short_answer("budget 5000", state, TODAY) == {
        "total_budget": Decimal("5000"),
    }
    assert interpret_short_answer("₱5,000", state, TODAY) == {
        "total_budget": Decimal("5000"),
    }
    assert interpret_short_answer("budget for 3 days is 5000", state, TODAY)["total_budget"] == Decimal("5000")
    assert interpret_short_answer("easy hikes only", state, TODAY) == {
        "activity_level": "easy",
    }
    assert interpret_short_answer("moderate trails", state, TODAY) == {
        "activity_level": "moderate",
    }
    assert interpret_short_answer("quiet places please", state, TODAY) == {
        "prefers_quiet": True,
    }
    assert interpret_short_answer("popular places are fine", state, TODAY) == {
        "prefers_quiet": False,
    }
    assert interpret_short_answer("leaving on Dec 5, 2026", state, TODAY) == {
        "travel_start_date": date(2026, 12, 5),
    }
    assert parse_travel_date("Dec 5, 2027", TODAY) == date(2027, 12, 5)


def test_flexible_departure_and_return_times_and_safe_disambiguation():
    assert interpret_short_answer("depart 8am", _state(), TODAY) == {
        "departure_time": time(8, 0),
    }
    assert interpret_short_answer("8am departure", _state(), TODAY) == {
        "departure_time": time(8, 0),
    }
    assert interpret_short_answer("return around 6pm", _state(), TODAY) == {
        "return_deadline": time(18, 0),
    }
    assert interpret_short_answer("leaving at 08:00, back by 18:00", _state(), TODAY) == {
        "departure_time": time(8, 0),
        "return_deadline": time(18, 0),
    }
    # "Make it 8am" stays empty when ambiguous...
    assert interpret_short_answer("Make it 8am", _state(), TODAY) == {}
    # ...but resolves unambiguously when departure_time is already set or assistant asked.
    assert interpret_short_answer(
        "Make it 8am", _state(departure_time=time(7, 0)), TODAY,
    ) == {"departure_time": time(8, 0)}
    assert interpret_short_answer(
        "Make it 8am", _state(), TODAY, last_assistant="What time do you want to depart?",
    ) == {"departure_time": time(8, 0)}



# --- hyphenated lengths, and replies that say more than the reader understands ----------


def test_hyphenated_lengths_are_read_like_spaced_ones():
    state = _state()
    assert interpret_short_answer("3-day beach getaway", state, TODAY) == {"day_count": 3}
    assert interpret_short_answer("3-day, 2-night trip", state, TODAY) == {
        "day_count": 3, "night_count": 2,
    }
    assert interpret_short_answer("2-night 3-day", state, TODAY) == {
        "day_count": 3, "night_count": 2,
    }


def test_a_reply_that_also_names_an_interest_goes_to_the_model(client, monkeypatch) -> None:
    """Live case: "3 days 2 nights beaches" got a canned "Got it: 3 days" and lost "beaches"."""
    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "true")
    get_settings.cache_clear()
    monkeypatch.setattr(ai_router_module, "get_osrm_client", lambda: CandidateOSRM())
    place = create_destination(client, headers=admin_headers(client))
    reply = json.dumps({
        "chat_response": "Beaches it is, for three days.", "state_updates": {},
        "intent": "plan_trip",
    })

    body = _ask(client, "3 days 2 nights beaches", reply, {
        "destination_ids": [place["destination_id"]],
    })

    assert body["model_id"] != "lakbay-fastpath"  # the model read it, not the canned reader


def test_a_plain_answer_still_skips_the_model(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "true")
    get_settings.cache_clear()
    monkeypatch.setattr(ai_router_module, "get_osrm_client", lambda: CandidateOSRM())
    place = create_destination(client, headers=admin_headers(client))
    reply = json.dumps({"chat_response": "MODEL REPLY", "state_updates": {}, "intent": "plan_trip"})

    body = _ask(client, "3 days 2 nights", reply, {"destination_ids": [place["destination_id"]]})

    assert body["model_id"] == "lakbay-fastpath"
    assert body["planning"]["state_updates"] == {"day_count": 3, "night_count": 2}
