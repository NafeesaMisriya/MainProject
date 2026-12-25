"""Create core RouteWise v2 domain tables (preferences, interests, journeys, usage ledger).

Revision ID: 0002_core_domain_tables
Revises: 0001_initial_users
Create Date: 2026-12-25 10:30:00
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0002_core_domain_tables"
down_revision = "0001_initial_users"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "provider_usage_ledger",
        sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
        sa.Column("service", sa.String(length=48), nullable=False),
        sa.Column("operation", sa.String(length=64), nullable=False),
        sa.Column("sku_tier", sa.String(length=32), nullable=False),
        sa.Column("field_mask_profile", sa.String(length=64), nullable=False),
        sa.Column("request_count", sa.Integer(), nullable=False, server_default="1"),
        sa.Column("matrix_elements", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("user_key", sa.String(length=140), nullable=False),
        sa.Column("status", sa.String(length=32), nullable=False, server_default="ok"),
        sa.Column("error_code", sa.String(length=64), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_usage_ledger_service", "provider_usage_ledger", ["service"])
    op.create_index("ix_usage_ledger_user_key", "provider_usage_ledger", ["user_key"])
    op.create_index("ix_usage_ledger_status", "provider_usage_ledger", ["status"])
    op.create_index("ix_usage_ledger_created_at", "provider_usage_ledger", ["created_at"])

    op.create_table(
        "user_preferences",
        sa.Column(
            "user_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            primary_key=True,
            nullable=False,
        ),
        sa.Column("preferred_categories", sa.JSON(), nullable=False),
        sa.Column("excluded_categories", sa.JSON(), nullable=False),
        sa.Column("preferred_cuisines", sa.JSON(), nullable=False),
        sa.Column("dietary_restrictions", sa.JSON(), nullable=False),
        sa.Column("strict_dietary", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("max_price_level", sa.Integer(), nullable=True),
        sa.Column("preferred_radius_meters", sa.Integer(), nullable=False, server_default="5000"),
        sa.Column("max_detour_minutes", sa.Integer(), nullable=False, server_default="15"),
        sa.Column("max_detour_meters", sa.Integer(), nullable=False, server_default="5000"),
        sa.Column(
            "personalisation_enabled", sa.Boolean(), nullable=False, server_default=sa.true()
        ),
        sa.Column(
            "proactive_voice_enabled", sa.Boolean(), nullable=False, server_default=sa.true()
        ),
        sa.Column("onboarding_completed", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )

    op.create_table(
        "user_interests",
        sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
        sa.Column(
            "user_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("category", sa.String(length=64), nullable=False),
        sa.Column("subcategory", sa.String(length=64), nullable=False, server_default=""),
        sa.Column("score", sa.Float(), nullable=False, server_default="0.8"),
        sa.Column("confidence", sa.Float(), nullable=False, server_default="0.9"),
        sa.Column("sources", sa.JSON(), nullable=False),
        sa.Column("user_confirmed", sa.Boolean(), nullable=False, server_default=sa.true()),
        sa.Column("active", sa.Boolean(), nullable=False, server_default=sa.true()),
        sa.Column("last_observed_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("user_id", "category", "subcategory", name="uq_user_interest_node"),
    )
    op.create_index("ix_user_interests_user_id", "user_interests", ["user_id"])

    op.create_table(
        "user_activities",
        sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
        sa.Column(
            "user_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("source", sa.String(length=48), nullable=False),
        sa.Column("activity_type", sa.String(length=32), nullable=False),
        sa.Column("category", sa.String(length=64), nullable=False),
        sa.Column("subcategory", sa.String(length=64), nullable=True),
        sa.Column("dedupe_key", sa.String(length=160), nullable=True),
        sa.Column("occurred_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_user_activities_user_id", "user_activities", ["user_id"])
    op.create_index("ix_user_activities_dedupe_key", "user_activities", ["dedupe_key"])
    op.create_index("ix_user_activities_occurred_at", "user_activities", ["occurred_at"])

    op.create_table(
        "saved_places",
        sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
        sa.Column(
            "user_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("place_id", sa.String(length=160), nullable=False),
        sa.Column("label", sa.String(length=200), nullable=False),
        sa.Column("category", sa.String(length=64), nullable=False, server_default="unmapped"),
        sa.Column("note", sa.String(length=300), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("user_id", "place_id", name="uq_saved_places_user_place"),
    )
    op.create_index("ix_saved_places_user_id", "saved_places", ["user_id"])

    op.create_table(
        "recommendation_feedback",
        sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
        sa.Column(
            "user_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("place_id", sa.String(length=160), nullable=False),
        sa.Column("category", sa.String(length=64), nullable=False, server_default="unmapped"),
        sa.Column("subcategory", sa.String(length=64), nullable=True),
        sa.Column("feedback_type", sa.String(length=32), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_rec_feedback_user_id", "recommendation_feedback", ["user_id"])
    op.create_index("ix_rec_feedback_place_id", "recommendation_feedback", ["place_id"])
    op.create_index("ix_rec_feedback_created_at", "recommendation_feedback", ["created_at"])

    op.create_table(
        "place_suppressions",
        sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
        sa.Column(
            "user_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("place_id", sa.String(length=160), nullable=False),
        sa.Column("reason", sa.String(length=32), nullable=False, server_default="not_interested"),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("user_id", "place_id", name="uq_place_suppressions_user_place"),
    )
    op.create_index("ix_place_suppressions_user_id", "place_suppressions", ["user_id"])
    op.create_index("ix_place_suppressions_expires_at", "place_suppressions", ["expires_at"])

    op.create_table(
        "journeys",
        sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
        sa.Column(
            "user_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("status", sa.String(length=32), nullable=False, server_default="active"),
        sa.Column("origin_lat", sa.Float(), nullable=False),
        sa.Column("origin_lng", sa.Float(), nullable=False),
        sa.Column("original_destination_place_id", sa.String(length=160), nullable=True),
        sa.Column("original_destination_name", sa.String(length=200), nullable=False),
        sa.Column("original_destination_lat", sa.Float(), nullable=False),
        sa.Column("original_destination_lng", sa.Float(), nullable=False),
        sa.Column(
            "active_target_type", sa.String(length=32), nullable=False, server_default="destination"
        ),
        sa.Column("active_target_stop_id", sa.String(length=36), nullable=True),
        sa.Column("active_target_name", sa.String(length=200), nullable=False),
        sa.Column("active_target_lat", sa.Float(), nullable=False),
        sa.Column("active_target_lng", sa.Float(), nullable=False),
        sa.Column("last_valid_polyline", sa.Text(), nullable=True),
        sa.Column("last_valid_distance_meters", sa.Integer(), nullable=True),
        sa.Column("last_valid_duration_seconds", sa.Integer(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_journeys_user_id", "journeys", ["user_id"])
    op.create_index("ix_journeys_status", "journeys", ["status"])

    op.create_table(
        "journey_stops",
        sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
        sa.Column(
            "journey_id",
            sa.String(length=36),
            sa.ForeignKey("journeys.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("place_id", sa.String(length=160), nullable=False),
        sa.Column("name", sa.String(length=200), nullable=False),
        sa.Column("category", sa.String(length=64), nullable=False, server_default="unmapped"),
        sa.Column("latitude", sa.Float(), nullable=False),
        sa.Column("longitude", sa.Float(), nullable=False),
        sa.Column("position", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("status", sa.String(length=32), nullable=False, server_default="pending"),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_journey_stops_journey_id", "journey_stops", ["journey_id"])


def downgrade() -> None:
    op.drop_table("journey_stops")
    op.drop_table("journeys")
    op.drop_table("place_suppressions")
    op.drop_table("recommendation_feedback")
    op.drop_table("saved_places")
    op.drop_table("user_activities")
    op.drop_table("user_interests")
    op.drop_table("user_preferences")
    op.drop_table("provider_usage_ledger")
