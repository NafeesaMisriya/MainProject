"""Feedback learning, dismissed suppression, and saved-place collection endpoints."""

from datetime import datetime
from typing import Literal

from fastapi import APIRouter, Header, Request
from pydantic import BaseModel, Field
from sqlalchemy import delete, select

from app.models.place import RecommendationFeedback, SavedPlace
from app.models.user import User

router = APIRouter(tags=["feedback"])

_DEFAULT_CLIENT_ID = "local-guest"


def _normalize_client_id(client_id: str | None) -> str:
    if not client_id:
        return _DEFAULT_CLIENT_ID
    cleaned = client_id.strip()[:120]
    return cleaned or _DEFAULT_CLIENT_ID


async def _get_or_create_user(session, client_key: str) -> User:
    user = (
        await session.execute(select(User).where(User.firebase_uid == client_key))
    ).scalar_one_or_none()
    if user is None:
        user = User(firebase_uid=client_key, tier="guest")
        session.add(user)
        await session.flush()
    return user


class FeedbackRequest(BaseModel):
    place_id: str = Field(min_length=1, max_length=256)
    category: str = Field(default="other", max_length=64)
    action: Literal["saved", "dismissed", "selected", "irrelevant", "visited"]
    provider: str = Field(default="geoapify", max_length=64)
    collection: Literal["saved", "want_to_try", "visited"] = "saved"
    user_note: str | None = Field(default=None, max_length=500)


class FeedbackResponse(BaseModel):
    status: str
    place_id: str
    action: str


class SavedPlaceResponse(BaseModel):
    place_id: str
    provider: str
    collection: str
    user_note: str | None = None
    created_at: datetime


@router.post("/feedback/recommendations", response_model=FeedbackResponse)
async def record_feedback(
    payload: FeedbackRequest,
    request: Request,
    x_routewise_client_id: str | None = Header(default=None),
) -> FeedbackResponse:
    """Persist user save/dismiss/visit feedback and update saved collections."""
    client_key = _normalize_client_id(x_routewise_client_id)
    session_factory = request.app.state.session_factory

    async with session_factory() as session:
        user = await _get_or_create_user(session, client_key)
        session.add(
            RecommendationFeedback(
                user_id=user.id,
                place_id=payload.place_id,
                category=payload.category.strip().lower(),
                action=payload.action,
            )
        )

        if payload.action in {"saved", "visited"}:
            target_collection = (
                "visited" if payload.action == "visited" else payload.collection
            )
            existing = (
                await session.execute(
                    select(SavedPlace).where(
                        SavedPlace.user_id == user.id,
                        SavedPlace.place_id == payload.place_id,
                    )
                )
            ).scalar_one_or_none()
            if existing is None:
                session.add(
                    SavedPlace(
                        user_id=user.id,
                        place_id=payload.place_id,
                        provider=payload.provider,
                        collection=target_collection,
                        user_note=payload.user_note,
                    )
                )
            else:
                existing.collection = target_collection
                if payload.user_note is not None:
                    existing.user_note = payload.user_note

        await session.commit()

    return FeedbackResponse(
        status="recorded",
        place_id=payload.place_id,
        action=payload.action,
    )


@router.get("/saved-places", response_model=list[SavedPlaceResponse])
async def list_saved_places(
    request: Request,
    x_routewise_client_id: str | None = Header(default=None),
) -> list[SavedPlaceResponse]:
    """Return user's saved place IDs and collections."""
    client_key = _normalize_client_id(x_routewise_client_id)
    session_factory = request.app.state.session_factory
    async with session_factory() as session:
        user = (
            await session.execute(select(User).where(User.firebase_uid == client_key))
        ).scalar_one_or_none()
        if user is None:
            return []
        rows = (
            await session.execute(
                select(SavedPlace)
                .where(SavedPlace.user_id == user.id)
                .order_by(SavedPlace.created_at.desc())
            )
        ).scalars().all()
        return [
            SavedPlaceResponse(
                place_id=r.place_id,
                provider=r.provider,
                collection=r.collection,
                user_note=r.user_note,
                created_at=r.created_at,
            )
            for r in rows
        ]


@router.delete("/saved-places/{place_id}")
async def delete_saved_place(
    place_id: str,
    request: Request,
    x_routewise_client_id: str | None = Header(default=None),
) -> dict[str, str]:
    """Remove a place from saved collections."""
    client_key = _normalize_client_id(x_routewise_client_id)
    session_factory = request.app.state.session_factory
    async with session_factory() as session:
        user = (
            await session.execute(select(User).where(User.firebase_uid == client_key))
        ).scalar_one_or_none()
        if user is not None:
            await session.execute(
                delete(SavedPlace).where(
                    SavedPlace.user_id == user.id,
                    SavedPlace.place_id == place_id,
                )
            )
            await session.commit()
    return {"status": "deleted", "place_id": place_id}


@router.delete("/feedback/dismissed")
async def clear_dismissed(
    request: Request,
    x_routewise_client_id: str | None = Header(default=None),
) -> dict[str, str]:
    """Clear dismissed suppression records for the active client/user."""
    client_key = _normalize_client_id(x_routewise_client_id)
    session_factory = request.app.state.session_factory
    async with session_factory() as session:
        user = (
            await session.execute(select(User).where(User.firebase_uid == client_key))
        ).scalar_one_or_none()
        if user is not None:
            await session.execute(
                delete(RecommendationFeedback).where(
                    RecommendationFeedback.user_id == user.id,
                    RecommendationFeedback.action == "dismissed",
                )
            )
            await session.commit()
    return {"status": "cleared"}

