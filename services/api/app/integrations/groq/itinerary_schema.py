"""Groq strict output shape for itinerary drafts.

The local Pydantic and business validators remain responsible for budgets,
catalog IDs, day counts, and the minimum number of options.
"""

_ACTIVITY_SCHEMA = {
    "type": "object",
    "properties": {
        "time": {"type": "string"},
        "duration_minutes": {"type": ["integer", "null"]},
        "category": {
            "type": ["string", "null"],
            "enum": ["sightseeing", "food", "transit", "stay", "rest", None],
        },
        "transit_buffer_minutes": {"type": ["integer", "null"]},
        "title": {"type": "string"},
        "description": {"type": "string"},
        "destination_id": {"type": ["integer", "null"]},
        "accommodation_id": {"type": ["integer", "null"]},
        "transportation_id": {"type": ["integer", "null"]},
        "estimated_cost": {"type": "string"},
        "notes": {"type": ["string", "null"]},
        "why_this_fits": {"type": ["string", "null"]},
        "local_tip": {"type": ["string", "null"]},
    },
    "required": [
        "time", "duration_minutes", "category", "transit_buffer_minutes",
        "title", "description", "destination_id", "accommodation_id",
        "transportation_id", "estimated_cost", "notes",
        "why_this_fits", "local_tip",
    ],
    "additionalProperties": False,
}

_DAY_SCHEMA = {
    "type": "object",
    "properties": {
        "day": {"type": "integer"},
        "title": {"type": "string"},
        "summary": {"type": "string"},
        "activities": {
            "type": "array",
            "items": _ACTIVITY_SCHEMA,
        },
    },
    "required": ["day", "title", "summary", "activities"],
    "additionalProperties": False,
}

ITINERARY_RESPONSE_FORMAT = {
    "type": "json_schema",
    "json_schema": {
        "name": "lakbay_itinerary_options",
        "strict": True,
        "schema": {
            "type": "object",
            "properties": {
                "options": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "properties": {
                            "option_number": {"type": "integer"},
                            "title": {"type": "string"},
                            "summary": {"type": "string"},
                            "estimated_total_cost": {"type": "string"},
                            "is_over_budget": {"type": "boolean"},
                            "days": {
                                "type": "array",
                                "items": _DAY_SCHEMA,
                            },
                        },
                        "required": [
                            "option_number", "title", "summary",
                            "estimated_total_cost", "is_over_budget", "days",
                        ],
                        "additionalProperties": False,
                    },
                },
            },
            "required": ["options"],
            "additionalProperties": False,
        },
    },
}

ITINERARY_REFINE_RESPONSE_FORMAT = {
    "type": "json_schema",
    "json_schema": {
        "name": "lakbay_itinerary_refine_preview",
        "strict": True,
        "schema": {
            "type": "object",
            "properties": {
                "change_summary": {"type": "string"},
                "days": {
                    "type": "array",
                    "items": _DAY_SCHEMA,
                },
            },
            "required": ["change_summary", "days"],
            "additionalProperties": False,
        },
    },
}
