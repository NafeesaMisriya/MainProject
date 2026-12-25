"""Mocked HTTP and unit tests for Google Places API (New), Routes API, and usage guard."""

from __future__ import annotations

import httpx
import pytest
from pydantic import SecretStr

from app.core.config import Settings
from app.core.errors import ExternalProviderError, QuotaExceededError
from app.providers.google_maps.field_masks import (
    AUTOCOMPLETE_SESSION,
    DISCOVERY_MINIMAL,
    PLACE_DETAILS_ENRICHED,
    ROUTES_MATRIX_BASIC,
    ROUTES_STANDARD,
    assert_safe_field_mask,
)
from app.providers.google_maps.maps_places_client import GooglePlacesClient
from app.providers.google_maps.models import LatLngPoint
from app.providers.google_maps.polyline import (
    decode_polyline,
    encode_polyline,
    haversine_meters,
    project_point_onto_polyline,
)
from app.providers.google_maps.routes_client import GoogleRoutesClient
from app.providers.google_maps.usage_tracker import ProviderUsageGuard


def _test_settings(**overrides: object) -> Settings:
    defaults: dict[str, object] = {
        "app_env": "test",
        "database_url": "sqlite+aiosqlite:///:memory:",
        "google_maps_backend_api_key": SecretStr("AIzaFakeBackendTestKey1234567890"),
        "google_places_daily_budget": 100,
        "google_routes_daily_budget": 100,
        "google_matrix_element_daily_budget": 100,
        "google_usage_safety_margin": 1.0,
    }
    defaults.update(overrides)
    return Settings(**defaults)  # type: ignore[arg-type]


def test_field_mask_guard_rejects_wildcards_and_empty_masks() -> None:
    assert assert_safe_field_mask(DISCOVERY_MINIMAL.mask) == DISCOVERY_MINIMAL.mask
    with pytest.raises(ValueError):
        assert_safe_field_mask("*")
    with pytest.raises(ValueError):
        assert_safe_field_mask("places.id,places.*")
    with pytest.raises(ValueError):
        assert_safe_field_mask("   ")


def test_polyline_roundtrip_haversine_and_projection() -> None:
    pts = [
        LatLngPoint(latitude=9.9312, longitude=76.2673),
        LatLngPoint(latitude=9.9816, longitude=76.2999),
        LatLngPoint(latitude=10.0261, longitude=76.3125),
    ]
    encoded = encode_polyline(pts)
    decoded = decode_polyline(encoded)
    assert len(decoded) == 3
    assert decoded[0].latitude == pytest.approx(9.9312, abs=1e-4)
    assert decoded[2].longitude == pytest.approx(76.3125, abs=1e-4)

    dist = haversine_meters(9.9312, 76.2673, 10.0261, 76.3125)
    assert 11_000.0 < dist < 12_500.0

    perp, chainage, total = project_point_onto_polyline(9.9816, 76.2999, pts)
    assert perp < 5.0
    assert 0.0 < chainage < total


@pytest.mark.asyncio
async def test_google_places_nearby_along_route_autocomplete_and_details() -> None:
    captured_headers: list[dict[str, str]] = []

    def handler(request: httpx.Request) -> httpx.Response:
        captured_headers.append(dict(request.headers))
        if request.url.path.endswith(":searchNearby"):
            return httpx.Response(
                200,
                json={
                    "places": [
                        {
                            "id": "ChIJ_test_1",
                            "displayName": {"text": "Malabar Spice Kitchen"},
                            "location": {"latitude": 9.935, "longitude": 76.270},
                            "primaryType": "indian_restaurant",
                            "types": ["indian_restaurant", "vegetarian_restaurant", "restaurant"],
                            "formattedAddress": "MG Road, Kochi",
                            "businessStatus": "OPERATIONAL",
                        }
                    ]
                },
            )
        if request.url.path.endswith(":searchText"):
            return httpx.Response(
                200,
                json={
                    "places": [
                        {
                            "id": "ChIJ_route_1",
                            "displayName": {"text": "Highway Coffee Roasters"},
                            "location": {"latitude": 9.982, "longitude": 76.301},
                            "primaryType": "cafe",
                            "types": ["cafe", "coffee_shop"],
                            "businessStatus": "OPERATIONAL",
                        }
                    ]
                },
            )
        if request.url.path.endswith(":autocomplete"):
            return httpx.Response(
                200,
                json={
                    "suggestions": [
                        {
                            "placePrediction": {
                                "placeId": "ChIJ_kochi",
                                "text": {"text": "Kochi, Kerala, India"},
                                "structuredFormat": {
                                    "mainText": {"text": "Kochi"},
                                    "secondaryText": {"text": "Kerala, India"},
                                },
                            }
                        }
                    ]
                },
            )
        if request.url.path.endswith("/places/ChIJ_test_1"):
            return httpx.Response(
                200,
                json={
                    "id": "ChIJ_test_1",
                    "displayName": {"text": "Malabar Spice Kitchen"},
                    "location": {"latitude": 9.935, "longitude": 76.270},
                    "primaryType": "indian_restaurant",
                    "types": ["indian_restaurant", "vegetarian_restaurant"],
                    "businessStatus": "OPERATIONAL",
                    "rating": 4.6,
                    "userRatingCount": 320,
                    "priceLevel": "PRICE_LEVEL_MODERATE",
                    "currentOpeningHours": {
                        "openNow": True,
                        "weekdayDescriptions": ["Monday: 8:00 AM - 10:00 PM"],
                    },
                },
            )
        return httpx.Response(404, json={"error": {"status": "NOT_FOUND", "message": "Not found"}})

    settings = _test_settings(google_route_matrix_enabled=True)
    guard = ProviderUsageGuard(settings)
    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http_client:
        client = GooglePlacesClient(settings, usage_guard=guard, http_client=http_client)

        nearby = await client.search_nearby(
            latitude=9.9312,
            longitude=76.2673,
            radius_meters=3000,
            included_types=["restaurant"],
            user_key="guest:u1",
        )
        assert len(nearby) == 1
        assert nearby[0].place_id == "ChIJ_test_1"
        assert nearby[0].rating is None  # Missing in DISCOVERY_MINIMAL — never fabricated
        assert "vegetarian" in nearby[0].dietary_tags
        assert captured_headers[0]["x-goog-fieldmask"] == DISCOVERY_MINIMAL.mask

        along = await client.search_text(
            text_query="cafe",
            encoded_polyline=encode_polyline(
                [
                    LatLngPoint(latitude=9.9312, longitude=76.2673),
                    LatLngPoint(latitude=10.0261, longitude=76.3125),
                ]
            ),
            user_key="guest:u1",
        )
        assert len(along) == 1
        assert along[0].place_id == "ChIJ_route_1"

        suggestions = await client.autocomplete(input_text="Kochi", user_key="guest:u1")
        assert len(suggestions) == 1
        assert suggestions[0].place_id == "ChIJ_kochi"
        assert captured_headers[2]["x-goog-fieldmask"] == AUTOCOMPLETE_SESSION.mask

        details = await client.get_place_details("ChIJ_test_1", enriched=True, user_key="guest:u1")
        assert details.rating == 4.6
        assert details.review_count == 320
        assert details.price_level == 2
        assert details.open_now is True
        assert captured_headers[3]["x-goog-fieldmask"] == PLACE_DETAILS_ENRICHED.mask

        assert await guard.get_today_usage("google_places") == 4


@pytest.mark.asyncio
async def test_google_routes_alternatives_matrix_and_403_detour_fallback() -> None:
    encoded = encode_polyline(
        [
            LatLngPoint(latitude=9.9312, longitude=76.2673),
            LatLngPoint(latitude=10.0261, longitude=76.3125),
        ]
    )
    matrix_forbidden = False

    def handler(request: httpx.Request) -> httpx.Response:
        if "computeRoutes" in str(request.url):
            assert request.headers["x-goog-fieldmask"] == ROUTES_STANDARD.mask
            body = request.read().decode("utf-8")
            is_via = '"intermediates"' in body
            return httpx.Response(
                200,
                json={
                    "routes": [
                        {
                            "distanceMeters": 14200 if is_via else 12000,
                            "duration": "1560s" if is_via else "1200s",
                            "staticDuration": "1200s",
                            "polyline": {"encodedPolyline": encoded},
                            "legs": [
                                {
                                    "distanceMeters": 12000,
                                    "duration": "1200s",
                                    "steps": [
                                        {
                                            "distanceMeters": 500,
                                            "staticDuration": "60s",
                                            "navigationInstruction": {
                                                "instructions": "Head north on MG Rd",
                                                "maneuver": "DEPART",
                                            },
                                        }
                                    ],
                                }
                            ],
                        }
                    ]
                },
            )
        if "computeRouteMatrix" in str(request.url):
            assert request.headers["x-goog-fieldmask"] == ROUTES_MATRIX_BASIC.mask
            if matrix_forbidden:
                return httpx.Response(
                    403,
                    json={"error": {"status": "PERMISSION_DENIED", "message": "Matrix disabled"}},
                )
            return httpx.Response(
                200,
                json=[
                    {
                        "originIndex": 0,
                        "destinationIndex": 0,
                        "distanceMeters": 6800,
                        "duration": "700s",
                        "condition": "ROUTE_EXISTS",
                        "status": {},
                    }
                ],
            )
        return httpx.Response(404)

    settings = _test_settings(google_route_matrix_enabled=True)
    guard = ProviderUsageGuard(settings)
    origin = LatLngPoint(latitude=9.9312, longitude=76.2673)
    dest = LatLngPoint(latitude=10.0261, longitude=76.3125)

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http_client:
        routes_client = GoogleRoutesClient(settings, usage_guard=guard, http_client=http_client)
        routes = await routes_client.compute_routes(
            origin=origin, destination=dest, user_key="guest:u1"
        )
        assert len(routes) == 1
        assert routes[0].distance_meters == 12000
        assert routes[0].duration_seconds == 1200
        assert routes[0].steps[0].instruction == "Head north on MG Rd"

        # Build a NormalizedPlace candidate
        from app.providers.google_maps.models import NormalizedPlace, PlaceProvenance

        cand = NormalizedPlace(
            place_id="p_detour",
            name="Stopover Cafe",
            latitude=9.98,
            longitude=76.30,
            provenance=PlaceProvenance(
                provider_place_id="p_detour",
                field_mask_profile="DISCOVERY_MINIMAL",
            ),
        )

        # 1) Matrix enabled -> exact detour via route_matrix
        detours_matrix = await routes_client.compute_exact_detours(
            origin=origin,
            destination=dest,
            base_distance_meters=12000,
            base_duration_seconds=1200,
            candidates=[cand],
            user_key="guest:u1",
        )
        assert detours_matrix["p_detour"].method == "route_matrix"
        assert detours_matrix["p_detour"].detour_distance_meters == 1600
        assert detours_matrix["p_detour"].detour_duration_seconds == 200

        # 2) Matrix 403 (Demo Key) -> automatic bounded compute_routes_fallback
        matrix_forbidden = True
        detours_fallback = await routes_client.compute_exact_detours(
            origin=origin,
            destination=dest,
            base_distance_meters=12000,
            base_duration_seconds=1200,
            candidates=[cand],
            user_key="guest:u1",
        )
        assert detours_fallback["p_detour"].method == "compute_routes_fallback"
        assert detours_fallback["p_detour"].detour_distance_meters == 2200
        assert detours_fallback["p_detour"].detour_duration_seconds == 360

        # 3) Matrix disabled (default for Demo Key) -> skips computeRouteMatrix completely (0 calls)
        no_matrix_settings = _test_settings(google_route_matrix_enabled=False)
        no_matrix_client = GoogleRoutesClient(
            no_matrix_settings, usage_guard=guard, http_client=http_client
        )
        detours_direct = await no_matrix_client.compute_exact_detours(
            origin=origin,
            destination=dest,
            base_distance_meters=12000,
            base_duration_seconds=1200,
            candidates=[cand],
            user_key="guest:u1",
        )
        assert detours_direct["p_detour"].method == "compute_routes_fallback"
        assert detours_direct["p_detour"].detour_duration_seconds == 360


@pytest.mark.asyncio
async def test_usage_guard_enforces_daily_budget_and_maps_missing_key() -> None:
    settings = _test_settings(google_places_daily_budget=1, google_usage_safety_margin=1.0)
    guard = ProviderUsageGuard(settings)

    def ok_handler(_req: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"places": []})

    async with httpx.AsyncClient(transport=httpx.MockTransport(ok_handler)) as http_client:
        client = GooglePlacesClient(settings, usage_guard=guard, http_client=http_client)
        await client.search_nearby(
            latitude=9.93, longitude=76.26, radius_meters=1000, user_key="guest:a"
        )
        with pytest.raises(QuotaExceededError):
            await client.search_nearby(
                latitude=10.50, longitude=76.90, radius_meters=1000, user_key="guest:a"
            )

    no_key_settings = _test_settings(google_maps_backend_api_key=None)
    client_no_key = GooglePlacesClient(no_key_settings)
    with pytest.raises(ExternalProviderError, match="not configured"):
        await client_no_key.search_nearby(latitude=9.93, longitude=76.26, radius_meters=1000)
