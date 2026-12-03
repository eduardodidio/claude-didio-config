"""Schema validation for War Room cards, alerts, and card-move operations.

Provides validation functions that return a list of error strings
(empty list = valid). Used by CLI scripts, the board HTTP server, and
the alert engine to reject malformed data at the creation boundary.

No external dependencies -- Python 3 stdlib only.
Works on POSIX, Windows, and MINGW (Git Bash).
"""

__all__ = [
    "VALID_CARD_STATUSES",
    "VALID_ALERT_TYPES",
    "VALID_ALERT_STATUSES",
    "VALID_PRIORITIES",
    "validate_card",
    "validate_alert",
    "validate_card_move",
    "validate_card_create_input",
    "validate_alert_create_input",
]

# ---------------------------------------------------------------------------
# Canonical value sets
# ---------------------------------------------------------------------------

VALID_CARD_STATUSES = frozenset({
    "incoming", "triaging", "promoted", "published", "deferred", "archived",
    "needs_input", "triage_failed",
})

VALID_ALERT_TYPES = frozenset({
    "needs_approval", "failed_pipeline", "low_confidence", "escalation",
})

VALID_ALERT_STATUSES = frozenset({
    "pending", "approved", "rejected", "expired",
})

VALID_PRIORITIES = frozenset({
    "low", "medium", "high", "max",
})

# ---------------------------------------------------------------------------
# Input validation (user-provided fields only, used at CLI/HTTP boundary)
# ---------------------------------------------------------------------------


def validate_card_create_input(data):
    """Validate user-provided fields for card creation.

    Required: title (non-empty string).
    Optional: priority (must be in VALID_PRIORITIES or None/absent),
              tags (must be a list if present),
              body (string if present),
              source (string if present).

    Returns a list of error message strings (empty = valid).
    """
    errors = []

    # title: required, non-empty string
    title = data.get("title")
    if title is None or (isinstance(title, str) and not title.strip()):
        errors.append("'title' is required and must be a non-empty string")
    elif not isinstance(title, str):
        errors.append("'title' must be a string")

    # priority: optional, but if present must be valid
    if "priority" in data and data["priority"] is not None:
        p = data["priority"]
        if not isinstance(p, str) or p not in VALID_PRIORITIES:
            errors.append(
                f"'priority' must be one of {sorted(VALID_PRIORITIES)} or null, "
                f"got {p!r}"
            )

    # priority_suggestion: alias for priority (used in full card objects)
    if "priority_suggestion" in data and data["priority_suggestion"] is not None:
        p = data["priority_suggestion"]
        if not isinstance(p, str) or p not in VALID_PRIORITIES:
            errors.append(
                f"'priority_suggestion' must be one of {sorted(VALID_PRIORITIES)} "
                f"or null, got {p!r}"
            )

    # tags: optional, must be list if present
    if "tags" in data and data["tags"] is not None:
        if not isinstance(data["tags"], list):
            errors.append("'tags' must be a list")

    # status: if provided at creation, must be valid
    if "status" in data:
        s = data["status"]
        if s not in VALID_CARD_STATUSES:
            errors.append(
                f"'status' must be one of {sorted(VALID_CARD_STATUSES)}, "
                f"got {s!r}"
            )

    return errors


def validate_alert_create_input(data):
    """Validate user-provided fields for alert creation.

    Required: type (valid alert type), title (non-empty string).
    Optional: confidence (float 0.0-1.0), card_id, description, suggestion.

    Returns a list of error message strings (empty = valid).
    """
    errors = []

    # type: required, must be valid
    atype = data.get("type")
    if atype is None or (isinstance(atype, str) and not atype.strip()):
        errors.append("'type' is required and must be a non-empty string")
    elif not isinstance(atype, str):
        errors.append("'type' must be a string")
    elif atype not in VALID_ALERT_TYPES:
        errors.append(
            f"'type' must be one of {sorted(VALID_ALERT_TYPES)}, got {atype!r}"
        )

    # title: required, non-empty string
    title = data.get("title")
    if title is None or (isinstance(title, str) and not title.strip()):
        errors.append("'title' is required and must be a non-empty string")
    elif not isinstance(title, str):
        errors.append("'title' must be a string")

    # confidence: optional, but if present must be 0.0-1.0
    if "confidence" in data and data["confidence"] is not None:
        c = data["confidence"]
        try:
            c = float(c)
            if c < 0.0 or c > 1.0:
                errors.append(
                    f"'confidence' must be between 0.0 and 1.0, got {c}"
                )
        except (TypeError, ValueError):
            errors.append(f"'confidence' must be a number, got {data['confidence']!r}")

    return errors


def validate_card_move(data):
    """Validate a card-move operation.

    Required: card_id (non-empty string), status (valid card status).

    Returns a list of error message strings (empty = valid).
    """
    errors = []

    card_id = data.get("card_id")
    if not card_id or not isinstance(card_id, str):
        errors.append("'card_id' is required and must be a non-empty string")

    status = data.get("status")
    if not status or not isinstance(status, str):
        errors.append("'status' is required and must be a non-empty string")
    elif status not in VALID_CARD_STATUSES:
        errors.append(
            f"'status' must be one of {sorted(VALID_CARD_STATUSES)}, "
            f"got {status!r}"
        )

    return errors


# ---------------------------------------------------------------------------
# Full-object validation (used for consistency checks on existing data)
# ---------------------------------------------------------------------------


def validate_card(data):
    """Validate a complete card object (all fields).

    Used for backward-compatibility checks on existing card files.

    Returns a list of error message strings (empty = valid).
    """
    errors = []

    # card_id: required string
    if not data.get("card_id") or not isinstance(data.get("card_id"), str):
        errors.append("'card_id' is required and must be a non-empty string")

    # title: required non-empty string
    title = data.get("title")
    if title is None or (isinstance(title, str) and not title.strip()):
        errors.append("'title' is required and must be a non-empty string")
    elif not isinstance(title, str):
        errors.append("'title' must be a string")

    # source: required string
    if not data.get("source") or not isinstance(data.get("source"), str):
        errors.append("'source' is required and must be a non-empty string")

    # created_at: required string
    if not data.get("created_at") or not isinstance(data.get("created_at"), str):
        errors.append("'created_at' is required and must be a non-empty string")

    # status: required, valid value
    status = data.get("status")
    if not status or not isinstance(status, str):
        errors.append("'status' is required")
    elif status not in VALID_CARD_STATUSES:
        errors.append(
            f"'status' must be one of {sorted(VALID_CARD_STATUSES)}, "
            f"got {status!r}"
        )

    # priority_suggestion: null or valid priority
    ps = data.get("priority_suggestion")
    if ps is not None:
        if not isinstance(ps, str) or ps not in VALID_PRIORITIES:
            errors.append(
                f"'priority_suggestion' must be one of {sorted(VALID_PRIORITIES)} "
                f"or null, got {ps!r}"
            )

    # tags: should be list if present
    tags = data.get("tags")
    if tags is not None and not isinstance(tags, list):
        errors.append("'tags' must be a list or null")

    return errors


def validate_alert(data):
    """Validate a complete alert object (all fields).

    Used for backward-compatibility checks on existing alert files.

    Returns a list of error message strings (empty = valid).
    """
    errors = []

    # alert_id: required string
    if not data.get("alert_id") or not isinstance(data.get("alert_id"), str):
        errors.append("'alert_id' is required and must be a non-empty string")

    # type: required, valid value
    atype = data.get("type")
    if not atype or not isinstance(atype, str):
        errors.append("'type' is required")
    elif atype not in VALID_ALERT_TYPES:
        errors.append(
            f"'type' must be one of {sorted(VALID_ALERT_TYPES)}, got {atype!r}"
        )

    # title: required non-empty string
    title = data.get("title")
    if title is None or (isinstance(title, str) and not title.strip()):
        errors.append("'title' is required and must be a non-empty string")
    elif not isinstance(title, str):
        errors.append("'title' must be a string")

    # confidence: required, 0.0-1.0
    confidence = data.get("confidence")
    if confidence is None:
        errors.append("'confidence' is required")
    else:
        try:
            c = float(confidence)
            if c < 0.0 or c > 1.0:
                errors.append(
                    f"'confidence' must be between 0.0 and 1.0, got {c}"
                )
        except (TypeError, ValueError):
            errors.append(f"'confidence' must be a number, got {confidence!r}")

    # created_at: required string
    if not data.get("created_at") or not isinstance(data.get("created_at"), str):
        errors.append("'created_at' is required and must be a non-empty string")

    # status: required, valid value
    status = data.get("status")
    if not status or not isinstance(status, str):
        errors.append("'status' is required")
    elif status not in VALID_ALERT_STATUSES:
        errors.append(
            f"'status' must be one of {sorted(VALID_ALERT_STATUSES)}, "
            f"got {status!r}"
        )

    return errors
