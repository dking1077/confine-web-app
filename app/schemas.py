from marshmallow import Schema, fields, validate, EXCLUDE
import logging

logger = logging.getLogger(__name__)


class RegisterSchema(Schema):
    email = fields.Email(required=True)
    password = fields.String(
        required=True,
        validate=validate.Length(min=8)
    )


class LoginSchema(Schema):
    email = fields.Email(required=True)
    password = fields.String(
        required=True
    )


class SearchSchema(Schema):
    search_input = fields.String(
        required=True,
        validate=validate.Length(min=1)
    )


class AddToPanelSchema(Schema):
    items = fields.List(
        fields.Integer(),
        required=True
    )
    panel = fields.String(
        required=True,
        validate=validate.OneOf(["workspace", "concepts", "semantics"])
    )


class RemoveFromPanelSchema(Schema):
    items = fields.List(
        fields.String(),
        required=True
    )
    panel = fields.String(
        required=True,
        validate=validate.OneOf(["workspace", "concepts", "semantics"])
    )


class AnalyzeItemsSchema(Schema):
    class Meta:
        unknown = EXCLUDE

    items = fields.List(
        fields.Integer(),
        required=True
    )


class ProcessItemsSchema(Schema):
    class Meta:
        unknown = EXCLUDE

    concept_ids = fields.List(
        fields.String(),
        required=True
    )
    semantic_ids = fields.List(
        fields.String(),
        required=True
    )
    instructions = fields.String(
        load_default=""
    )
    input_text = fields.String(
        load_default=""
    )


def validate_concepts(ai_client, tracks_lyrics):
    for attempt in range(3):
        concepts = ai_client.get_concepts(tracks_lyrics)

        if not isinstance(concepts, list) or len(concepts) != len(tracks_lyrics):
            logger.warning("invalid concepts response, attempt %s: %r", attempt + 1, concepts)
            continue

        valid = True
        for item in concepts:
            if not isinstance(item, dict):
                valid = False
            elif "commontrack_id" not in item or "track" not in item:
                valid = False
            elif not isinstance(item.get("concepts"), list):
                valid = False
        if valid:
            return concepts

        logger.warning("invalid concepts item, attempt %s", attempt + 1)
    return None


def validate_semantics(ai_client, tracks_lyrics):
    for attempt in range(3):
        semantics = ai_client.get_semantics(tracks_lyrics)

        if not isinstance(semantics, list) or len(semantics) != len(tracks_lyrics):
            logger.warning("invalid semantics response, attempt %s: %r", attempt + 1, semantics)
            continue

        valid = True
        for item in semantics:
            if not isinstance(item, dict):
                valid = False
            elif "commontrack_id" not in item or "track" not in item:
                valid = False
            elif not isinstance(item.get("semantics"), list):
                valid = False
        if valid:
            return semantics

        logger.warning("invalid semantics item, attempt %s", attempt + 1)
    return None
