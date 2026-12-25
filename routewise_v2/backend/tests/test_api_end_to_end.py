"""End-to-end integration tests for RouteWise v2 REST endpoints, Journeys, and Discovery."""

from __future__ import annotations

from pathlib import Path

import httpx
import pytest
from pydantic import SecretStr

from app.api.dependencies.providers import get_places_client, get_routes_client
from app.core.config import Settings
from app.core.database import Base
from app.main import create_app
from app.providers.google_maps.maps_places_client import GooglePlacesClient
from app.providers.google_maps.models import LatLngPoint
from app.providers.google_maps.polyline import encode_polyline
from app.providers.google_maps.routes_client import GoogleRoutesClient
from app.providers.google_maps.usage_tracker import ProviderUsageGuard


def _mock_google_transport(*, fail_routes: bool = False) -> httpx.MockTransport:
    encoded = encode_polyline(
        [
            LatLngPoint(latitude=9.9312, longitude=76.2673),
            LatLngPoint(latitude=9.9816, longitude=76.2999),
            LatLngPoint(latitude=10.0261, longitude=76.3125),
        ]
    )

    def handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "searchNearby" in url:
            return httpx.Response(
                200,
                json={
                    "places": [
                        {
                            "id": "ChIJ_exp_1",
                            "displayName": {"text": "Kochi Heritage Cafe"},
                            "location": {"latitude": 9.934, "longitude": 76.269},
                            "primaryType": "cafe",
                            "types": ["cafe", "coffee_shop"],
                            "formattedAddress": "Fort Kochi",
                            "businessStatus": "OPERATIONAL",
                        },
                        {
                            "id": "ChIJ_exp_2",
                            "displayName": {"text": "Malabar Spice Kitchen"},
                            "location": {"latitude": 9.936, "longitude": 76.271},
                            "primaryType": "indian_restaurant",
                            "types": ["indian_restaurant", "vegetarian_restaurant"],
                            "formattedAddress": "MG Road, Kochi",
                            "businessStatus": "OPERATIONAL",
                        },
                    ]
                },
            )
        if "searchText" in url:
            return httpx.Response(
                200,
                json={
                    "places": [
                        {
                            "id": "ChIJ_route_stop",
                            "displayName": {"text": "Edappally Green Veg"},
                            "location": {"latitude": 9.982, "longitude": 76.300},
                            "primaryType": "vegetarian_restaurant",
                            "types": ["vegetarian_restaurant", "restaurant"],
                            "formattedAddress": "NH 66, Edappally",
                            "businessStatus": "OPERATIONAL",
                        }
                    ]
                },
            )
        if "/places/" in url and request.method == "GET":
            pid = url.rsplit("/", 1)[-1]
            meta = {
                "ChIJ_exp_1": (
                    "Kochi Heritage Cafe",
                    9.934,
                    76.269,
                    "cafe",
                    ["cafe", "coffee_shop"],
                ),
                "ChIJ_exp_2": (
                    "Malabar Spice Kitchen",
                    9.936,
                    76.271,
                    "indian_restaurant",
                    ["indian_restaurant", "vegetarian_restaurant"],
                ),
                "ChIJ_route_stop": (
                    "Edappally Green Veg",
                    9.982,
                    76.300,
                    "vegetarian_restaurant",
                    ["vegetarian_restaurant", "restaurant"],
                ),
            }
            name, lat, lng, ptype, ptypes = meta.get(
                pid, (f"Place {pid}", 9.982, 76.300, "cafe", ["cafe"])
            )
            return httpx.Response(
                200,
                json={
                    "id": pid,
                    "displayName": {"text": name},
                    "location": {"latitude": lat, "longitude": lng},
                    "primaryType": ptype,
                    "types": ptypes,
                    "businessStatus": "OPERATIONAL",
                    "rating": 4.6,
                    "userRatingCount": 240,
                    "priceLevel": "PRICE_LEVEL_MODERATE",
                    "currentOpeningHours": {"openNow": True},
                },
            )
        if "computeRouteMatrix" in url:
            return httpx.Response(
                403,
                json={"error": {"status": "PERMISSION_DENIED", "message": "Demo key"}},
            )
        if "computeRoutes" in url:
            if fail_routes:
                return httpx.Response(
                    503,
                    json={"error": {"status": "UNAVAILABLE", "message": "Routes down"}},
                )
            body = request.read().decode("utf-8")
            is_via = '"intermediates"' in body
            return httpx.Response(
                200,
                json={
                    "routes": [
                        {
                            "distanceMeters": 13500 if is_via else 12000,
                            "duration": "1440s" if is_via else "1200s",
                            "staticDuration": "1200s",
                            "polyline": {"encodedPolyline": encoded},
                            "legs": [],
                        }
                    ]
                },
            )
        return httpx.Response(200, json={})

    return httpx.MockTransport(handler)


@pytest.mark.asyncio
async def test_preferences_interests_discovery_feedback_and_journey_invariants(
    tmp_path: Path,
) -> None:
    db_file = tmp_path / "e2e_v2.db"
    settings = Settings(
        app_env="test",
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        google_maps_backend_api_key=SecretStr("AIzaFakeBackendTestKey1234567890"),
        google_usage_safety_margin=1.0,
    )
    app = create_app(settings)

    async with app.state.engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    routes_fail_flag = {"fail": False}
    mock_http_ok = httpx.AsyncClient(transport=_mock_google_transport(fail_routes=False))
    mock_http_fail = httpx.AsyncClient(transport=_mock_google_transport(fail_routes=True))
    guard = ProviderUsageGuard(settings)

    app.dependency_overrides[get_places_client] = lambda: GooglePlacesClient(
        settings, usage_guard=guard, http_client=mock_http_ok
    )
    app.dependency_overrides[get_routes_client] = lambda: GoogleRoutesClient(
        settings,
        usage_guard=guard,
        http_client=mock_http_fail if routes_fail_flag["fail"] else mock_http_ok,
    )

    guest_a = {"X-RouteWise-Client-Id": "guest-alpha-01"}
    guest_b = {"X-RouteWise-Client-Id": "guest-beta-02"}

    try:
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            # 1) Onboarding preferences & sensitive-trait blocking
            pref_res = await client.put(
                "/v1/preferences",
                headers=guest_a,
                json={
                    "preferred_categories": ["food", "cafes"],
                    "dietary_restrictions": ["vegetarian"],
                    "strict_dietary": True,
                    "preferred_radius_meters": 4000,
                    "onboarding_completed": True,
                },
            )
            assert pref_res.status_code == 200
            assert pref_res.json()["onboarding_completed"] is True

            bad_trait = await client.put(
                "/v1/interests/profile",
                headers=guest_a,
                json={"interests": [{"category": "religion", "active": True}]},
            )
            assert bad_trait.status_code == 400

            # 2) Automatic Explore mode recommendations (no destination)
            exp_res = await client.post(
                "/v1/recommendations/personalized",
                headers=guest_a,
                json={"latitude": 9.9312, "longitude": 76.2673, "mode": "explore"},
            )
            assert exp_res.status_code == 200
            exp_body = exp_res.json()
            assert exp_body["limited_mode"] is False
            assert len(exp_body["decision"]["recommendations"]) == 2
            assert exp_body["enriched_count"] >= 1

            # 3) Dislike feedback suppresses place on subsequent Explore refresh
            fb_res = await client.post(
                "/v1/recommendations/feedback",
                headers=guest_a,
                json={
                    "place_id": "ChIJ_exp_1",
                    "category": "cafes",
                    "feedback_type": "not_interested",
                },
            )
            assert fb_res.status_code == 201
            assert fb_res.json()["suppressed"] is True

            exp_res2 = await client.post(
                "/v1/recommendations/personalized",
                headers=guest_a,
                json={"latitude": 9.9312, "longitude": 76.2673, "mode": "explore"},
            )
            remaining_ids = [
                r["place"]["place_id"] for r in exp_res2.json()["decision"]["recommendations"]
            ]
            assert "ChIJ_exp_1" not in remaining_ids

            # 4) Destination mode route compute + route-aware discovery + exact detour
            route_res = await client.post(
                "/v1/routes/compute",
                headers=guest_a,
                json={
                    "origin": {"latitude": 9.9312, "longitude": 76.2673},
                    "destination": {"latitude": 10.0261, "longitude": 76.3125},
                },
            )
            assert route_res.status_code == 200
            route_obj = route_res.json()["routes"][0]

            dst_res = await client.post(
                "/v1/recommendations/personalized",
                headers=guest_a,
                json={
                    "latitude": 9.9312,
                    "longitude": 76.2673,
                    "mode": "destination_preview",
                    "encoded_polyline": route_obj["encoded_polyline"],
                    "destination_lat": 10.0261,
                    "destination_lng": 76.3125,
                    "base_route_distance_meters": route_obj["distance_meters"],
                    "base_route_duration_seconds": route_obj["duration_seconds"],
                },
            )
            assert dst_res.status_code == 200
            dst_body = dst_res.json()
            assert dst_body["detour_method"] == "compute_routes_fallback"
            top_rec = dst_body["decision"]["recommendations"][0]
            assert top_rec["detour_duration_seconds"] == 240
            assert top_rec["detour_distance_meters"] == 1500

            # 5) Journey start, stopover addition preserving original_destination, owner isolation
            j_res = await client.post(
                "/v1/journeys",
                headers=guest_a,
                json={
                    "origin_lat": 9.9312,
                    "origin_lng": 76.2673,
                    "destination_place_id": "ChIJ_dest_aluva",
                    "destination_name": "Aluva Metro Station",
                    "destination_lat": 10.0261,
                    "destination_lng": 76.3125,
                },
            )
            assert j_res.status_code == 201
            jid = j_res.json()["id"]
            assert j_res.json()["original_destination"]["name"] == "Aluva Metro Station"

            # Guest B cannot access Guest A's journey
            forbidden_res = await client.get(f"/v1/journeys/{jid}", headers=guest_b)
            assert forbidden_res.status_code == 403

            # Adding a stop updates active_target to stop while keeping original_destination intact
            stop_res = await client.post(
                f"/v1/journeys/{jid}/stops",
                headers=guest_a,
                json={
                    "place_id": "ChIJ_route_stop",
                    "name": "Edappally Green Veg",
                    "category": "food",
                    "latitude": 9.982,
                    "longitude": 76.300,
                },
            )
            assert stop_res.status_code == 200
            stop_body = stop_res.json()
            assert stop_body["original_destination"]["name"] == "Aluva Metro Station"
            assert stop_body["active_target"]["type"] == "stop"
            assert stop_body["active_target"]["name"] == "Edappally Green Veg"
            stop_id = stop_body["stops"][0]["id"]

            # Failing reroute when adding another stop preserves previous journey state intact
            routes_fail_flag["fail"] = True
            fail_stop = await client.post(
                f"/v1/journeys/{jid}/stops",
                headers=guest_a,
                json={
                    "place_id": "ChIJ_fail_stop",
                    "name": "Unreachable Stop",
                    "category": "cafes",
                    "latitude": 9.99,
                    "longitude": 76.31,
                },
            )
            assert fail_stop.status_code == 503
            routes_fail_flag["fail"] = False
            check_j = await client.get(f"/v1/journeys/{jid}", headers=guest_a)
            assert len(check_j.json()["stops"]) == 1

            # Completing stop automatically advances active_target back to original_destination
            comp_res = await client.post(
                f"/v1/journeys/{jid}/stops/{stop_id}/complete",
                headers=guest_a,
                json={},
            )
            assert comp_res.status_code == 200
            assert comp_res.json()["active_target"]["type"] == "destination"
            assert comp_res.json()["active_target"]["name"] == "Aluva Metro Station"
            assert stop_id in comp_res.json()["completed_stop_ids"]
    finally:
        await mock_http_ok.aclose()
        await mock_http_fail.aclose()
        await app.state.engine.dispose()
