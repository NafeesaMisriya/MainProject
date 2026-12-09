"""Tests for provider interfaces, adapters, dev-only gating, and config swap."""

import httpx
import pytest
from app.core.config import Settings
from app.schemas.common import GeoPoint
from app.services.providers.base import ProviderConfigError, ProviderDisabledError
from app.services.providers.geoapify_geocoding import GeoapifyGeocodingProvider
from app.services.providers.geoapify_places import GeoapifyPlacesProvider
from app.services.providers.google_stub import (
    GoogleGeocodingStub,
    GooglePlacesStub,
    GoogleRoutesStub,
)
from app.services.providers.local_fixture_provider import (
    LocalFixtureGeocodingProvider,
    LocalFixturePlacesProvider,
    LocalFixtureRoutingProvider,
)
from app.services.providers.ors_routing import OpenRouteServiceRoutingProvider
from app.services.providers.overpass_places import OverpassPlacesProvider
from app.services.providers.registry import ProviderRegistry


async def test_geoapify_places_normalizes_missing_rating_and_hours_honestly() -> None:
    payload = {
        "features": [
            {
                "type": "Feature",
                "geometry": {"type": "Point", "coordinates": [76.62, 10.06]},
                "properties": {
                    "place_id": "geo:123",
                    "name": "Example Town Cafe",
                    "categories": ["catering.cafe"],
                    "formatted": "Main Road, Example Town",
                    "distance": 420.5,
                },
            }
        ]
    }

    def handler(request: httpx.Request) -> httpx.Response:
        assert "api.geoapify.com/v2/places" in str(request.url)
        return httpx.Response(200, json=payload)

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
        provider = GeoapifyPlacesProvider(api_key="test-key", http_client=client)
        places = await provider.search_nearby(
            center=GeoPoint(latitude=10.06, longitude=76.62),
            radius_meters=2000,
            categories=["cafe"],
        )

    assert len(places) == 1
    place = places[0]
    assert place.name == "Example Town Cafe"
    assert place.category == "cafe"
    assert place.rating is None
    assert place.review_count is None
    assert place.opening_hours_text is None
    assert place.photo_url is None
    assert place.data_availability["rating"] == "unavailable"
    assert place.data_availability["opening_hours"] == "unavailable"
    assert "OpenStreetMap" in place.attribution


async def test_geoapify_places_preserves_present_opening_hours() -> None:
    payload = {
        "features": [
            {
                "type": "Feature",
                "geometry": {"type": "Point", "coordinates": [76.26, 9.93]},
                "properties": {
                    "place_id": "geo:456",
                    "name": "Harbour Coffee",
                    "categories": ["catering.cafe"],
                    "opening_hours": "Mo-Su 08:00-22:00",
                },
            }
        ]
    }

    async with httpx.AsyncClient(
        transport=httpx.MockTransport(lambda _r: httpx.Response(200, json=payload))
    ) as client:
        provider = GeoapifyPlacesProvider(api_key="test-key", http_client=client)
        places = await provider.search_nearby(
            center=GeoPoint(latitude=9.93, longitude=76.26),
            radius_meters=1500,
            categories=["cafe"],
        )

    assert places[0].opening_hours_text == "Mo-Su 08:00-22:00"
    assert places[0].data_availability["opening_hours"] == "available"
    assert places[0].rating is None


async def test_geoapify_geocoding_normalizes_candidates() -> None:
    payload = {
        "results": [
            {
                "place_id": "geo:city:1",
                "name": "Sample City",
                "formatted": "Sample City, Kerala, India",
                "lat": 10.06,
                "lon": 76.62,
                "country": "India",
                "state": "Kerala",
            }
        ]
    }

    async with httpx.AsyncClient(
        transport=httpx.MockTransport(lambda _r: httpx.Response(200, json=payload))
    ) as client:
        provider = GeoapifyGeocodingProvider(api_key="test-key", http_client=client)
        results = await provider.geocode("Sample City")

    assert len(results) == 1
    assert results[0].place_id == "geo:city:1"
    assert results[0].location.latitude == 10.06


async def test_ors_routing_normalizes_steps_and_advisory_flag() -> None:
    payload = {
        "features": [
            {
                "type": "Feature",
                "geometry": {
                    "type": "LineString",
                    "coordinates": [[76.62, 10.06], [76.80, 10.07], [77.06, 10.08]],
                },
                "properties": {
                    "summary": {"distance": 52400.0, "duration": 4800.0},
                    "segments": [
                        {
                            "steps": [
                                {
                                    "instruction": "Head east on NH 85",
                                    "distance": 12000.0,
                                    "duration": 900.0,
                                    "type": 11,
                                }
                            ]
                        }
                    ],
                },
            }
        ]
    }

    async with httpx.AsyncClient(
        transport=httpx.MockTransport(lambda _r: httpx.Response(200, json=payload))
    ) as client:
        provider = OpenRouteServiceRoutingProvider(
            api_key="test-ors-key", http_client=client
        )
        route = await provider.compute_route(
            origin=GeoPoint(latitude=10.06, longitude=76.62),
            destination=GeoPoint(latitude=10.08, longitude=77.06),
        )

    assert route.provider == "ors"
    assert route.is_advisory is True
    assert len(route.geometry_points) == 3
    assert route.distance_meters == 52400.0
    assert route.steps[0].instruction == "Head east on NH 85"
    assert "openrouteservice" in route.attribution


async def test_overpass_blocked_in_production_and_when_disabled() -> None:
    prod_settings = Settings(
        app_env="production",
        database_url="postgresql://u:p@ep-test.neon.tech/neondb?sslmode=require",
        enable_overpass_dev_fallback=True,
    )
    prod_overpass = OverpassPlacesProvider(settings=prod_settings)
    with pytest.raises(ProviderDisabledError):
        await prod_overpass.search_nearby(
            center=GeoPoint(latitude=10.0, longitude=76.0),
            radius_meters=1000,
            categories=["cafe"],
        )

    dev_disabled = Settings(app_env="development", enable_overpass_dev_fallback=False)
    with pytest.raises(ProviderDisabledError):
        await OverpassPlacesProvider(settings=dev_disabled).search_nearby(
            center=GeoPoint(latitude=10.0, longitude=76.0),
            radius_meters=1000,
            categories=["cafe"],
        )


async def test_google_stubs_raise_disabled() -> None:
    pt = GeoPoint(latitude=10.0, longitude=76.0)
    with pytest.raises(ProviderDisabledError):
        await GooglePlacesStub().search_nearby(pt, 1000, ["cafe"])
    with pytest.raises(ProviderDisabledError):
        await GoogleRoutesStub().compute_route(pt, pt)
    with pytest.raises(ProviderDisabledError):
        await GoogleGeocodingStub().geocode("test")


def test_provider_registry_swaps_by_config_only() -> None:
    fixture_registry = ProviderRegistry.from_settings(
        Settings(
            places_provider="local_fixture",
            routing_provider="local_fixture",
            geocoding_provider="local_fixture",
        )
    )
    assert fixture_registry.places.name == "local_fixture"
    assert fixture_registry.routing.name == "local_fixture"
    assert fixture_registry.geocoding.name == "local_fixture"

    geo_registry = ProviderRegistry.from_settings(
        Settings(
            places_provider="geoapify",
            routing_provider="ors",
            geocoding_provider="geoapify",
        )
    )
    assert geo_registry.places.name == "geoapify"
    assert geo_registry.routing.name == "ors"
    assert geo_registry.geocoding.name == "geoapify"

    with pytest.raises(ProviderDisabledError):
        ProviderRegistry.from_settings(Settings(places_provider="google"))


async def test_local_fixture_providers_work_without_api_keys() -> None:
    center = GeoPoint(latitude=10.0, longitude=76.0)
    dest = GeoPoint(latitude=10.05, longitude=76.05)

    places = await LocalFixturePlacesProvider().search_nearby(
        center=center, radius_meters=2000, categories=["cafe", "fuel"]
    )
    assert len(places) >= 1
    assert all(p.provider == "local_fixture" for p in places)
    assert all(p.rating is None for p in places)

    route = await LocalFixtureRoutingProvider().compute_route(center, dest)
    assert route.provider == "local_fixture"
    assert route.is_advisory is True
    assert route.distance_meters > 0

    candidates = await LocalFixtureGeocodingProvider().geocode("Test Town", bias_center=center)
    assert len(candidates) == 1
    assert candidates[0].provider == "local_fixture"


async def test_missing_api_keys_raise_provider_config_error() -> None:
    pt = GeoPoint(latitude=10.0, longitude=76.0)
    with pytest.raises(ProviderConfigError):
        await GeoapifyPlacesProvider(api_key=None).search_nearby(pt, 1000, ["cafe"])
    with pytest.raises(ProviderConfigError):
        await GeoapifyGeocodingProvider(api_key="").geocode("Sample")
    with pytest.raises(ProviderConfigError):
        await OpenRouteServiceRoutingProvider(api_key=None).compute_route(pt, pt)

