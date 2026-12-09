import json

from app.features.ai.schemas import AIChatRequest
from app.integrations.groq.prompts import CHAT_PROMPT_VERSION, build_chat_messages


def _system_prompt(**request) -> str:
    messages = build_chat_messages(request=AIChatRequest(message="Suggest a trip", **request))
    return messages[0]["content"]


def test_planning_chat_is_told_not_to_write_itineraries_in_chat():
    prompt = _system_prompt(planning_state={"origin": {"label": "Davao City"}})

    assert "Never write a day-by-day" in prompt
    assert "Generate itinerary" in prompt
    # The old instruction invited the model to draft itineraries in chat.
    assert "itinerary ideas" not in prompt
    assert "suggest destinations, budget tips" in prompt


def test_plain_chat_keeps_its_original_scope():
    prompt = _system_prompt()

    assert "itinerary ideas" in prompt
    assert "Never write a day-by-day" not in prompt


def test_the_prompt_version_changed_with_the_rules():
    assert CHAT_PROMPT_VERSION == "phase5_chat_v20_claims"


def test_prompt_answers_first_in_a_local_voice():
    prompt = _system_prompt()

    assert "answer the traveler's actual question first" in prompt
    assert "Bisaya" in prompt
    assert "never by road" in prompt  # islands are reached from a pier


def test_planning_prompt_asks_for_intent_and_suggested_replies():
    prompt = _system_prompt(planning_state={"origin": {"label": "Davao City"}})

    assert "`intent`" in prompt and "plan_trip" in prompt
    assert "show_places" in prompt and "`place_query`" in prompt
    assert "`suggested_replies`" in prompt
    assert "do not turn every reply into a planning checklist" in prompt


def test_planning_prompt_has_card_rules_for_picked_places():
    prompt = _system_prompt(planning_state={"origin": {"label": "Davao City"}})

    assert "CARD RULES" in prompt
    # A named place is added or answered, never turned into a list of five.
    assert 'never use intent "show_places" for it' in prompt
    # With picks the model expects a short list, and never re-offers a pick.
    assert "at most 3 cards" in prompt
    assert "already in `picked_places`" in prompt
    # No leftover contradiction with the card rules.
    assert "Show at most 5 places" not in prompt


def test_plain_chat_has_no_card_rules():
    assert "CARD RULES" not in _system_prompt()


def test_planning_state_sends_only_the_details_the_traveler_set():
    messages = build_chat_messages(request=AIChatRequest(
        message="3 days, 2 of us",
        planning_state={
            "origin": {"label": "Davao City"},
            "day_count": 3,
            "traveler_count": 2,
            "interests": ["beaches"],
        },
    ))
    state = json.loads(messages[-1]["content"])["planning_state"]

    assert state["origin"]["label"] == "Davao City"
    assert state["day_count"] == 3
    assert state["traveler_count"] == 2
    assert state["interests"] == ["beaches"]
    # Unset details are left out; conversation.missing_details lists what is needed.
    assert "total_budget" not in state
    assert "night_count" not in state
    assert "destination_ids" not in state
