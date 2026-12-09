"""Synthetic local fixture providers for unit/integration tests & demo mode ONLY."""

from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace, GeocodeCandidate
from app.schemas.route import RoutePlan, RouteStep
from app.services.providers.base import (
    GeocodingProvider,
    PlacesProvider,
    RoutingProvider,
    haversine_meters,
)

FIXTURE_ATTRIBUTION = "Synthetic Test Fixtures (Non-Production)"


class LocalFixturePlacesProvider(PlacesProvider):
    """Deterministic synthetic PlacesProvider for tests and demo mode only."""

    name = "local_fixture"
    attribution = FIXTURE_ATTRIBUTION

    async def search_nearby(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
        limit: int = 20,
    ) -> list[CanonicalPlace]:
        samples = [
            (
                "fixture:cafe:1",
                "Synthetic Test Cafe",
                "cafe",
                0.002,
                0.001,
                "08:00-20:00",
            ),
            (
                "fixture:fuel:1",
                "Synthetic Test Fuel Station",
                "fuel",
                0.004,
                -0.002,
                None,
            ),
            (
                "fixture:attraction:1",
                "Synthetic Test Viewpoint",
                "tourist_attraction",
                -0.003,
                0.003,
                None,
            ),
        ]
        results: list[CanonicalPlace] = []
        allowed = {c.lower() for c in categories}
        for pid, name, cat, dlat, dlng, hours in samples:
            if allowed and cat not in allowed:
                continue
            pt = GeoPoint(
                latitude=max(-89.9, min(89.9, center.latitude + dlat)),
                longitude=max(-179.9, min(179.9, center.longitude + dlng)),
            )
            dist = round(haversine_meters(center, pt), 1)
            if dist > radius_meters:
                continue
            results.append(
                CanonicalPlace(
                    place_id=pid,
                    provider=self.name,
                    name=name,
                    category=cat,
                    categories=[cat],
                    location=pt,
                    distance_meters=dist,
                    opening_hours_text=hours,
                    data_availability={
                        "rating": "unavailable",
                        "opening_hours": "available" if hours else "unavailable",
                        "photo": "unavailable",
                    },
                    attribution=self.attribution,
                )
            )
        return results[:limit]

    async def get_place_details(self, place_id: str) -> CanonicalPlace | None:
        if not place_id.startswith("fixture:"):
            return None
        return CanonicalPlace(
            place_id=place_id,
            provider=self.name,
            name="Synthetic Test Place",
            category="cafe",
            categories=["cafe"],
            location=GeoPoint(latitude=0.0, longitude=0.0),
            attribution=self.attribution,
        )


class LocalFixtureRoutingProvider(RoutingProvider):
    """Deterministic synthetic RoutingProvider for tests only."""

    name = "local_fixture"
    attribution = FIXTURE_ATTRIBUTION

    async def compute_route(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        profile: str = "driving-car",
    ) -> RoutePlan:
        waypoints = [origin, *(intermediates or []), destination]
        total_dist = sum(
            haversine_meters(waypoints[i], waypoints[i + 1])
            for i in range(len(waypoints) - 1)
        )
        duration = round(total_dist / 12.0, 1)
        return RoutePlan(
            provider=self.name,
            geometry_points=waypoints,
            distance_meters=round(total_dist, 1),
            duration_seconds=duration,
            steps=[
                RouteStep(
                    instruction="Head toward destination (synthetic test step)",
                    distance_meters=round(total_dist, 1),
                    duration_seconds=duration,
                    maneuver_type="depart",
                )
            ],
            attribution=self.attribution,
            is_advisory=True,
        )


class LocalFixtureGeocodingProvider(GeocodingProvider):
    """Deterministic synthetic GeocodingProvider for tests only."""

    name = "local_fixture"
    attribution = FIXTURE_ATTRIBUTION

    async def geocode(
        self,
        query: str,
        bias_center: GeoPoint | None = None,
        limit: int = 5,
    ) -> list[GeocodeCandidate]:
        cleaned = query.strip()
        if not cleaned or "zzzz" in cleaned.lower() or "nomatch" in cleaned.lower():
            return []
        base = bias_center or GeoPoint(latitude=0.0, longitude=0.0)
        pt = GeoPoint(
            latitude=max(-89.9, min(89.9, base.latitude + 0.03)),
            longitude=max(-179.9, min(179.9, base.longitude + 0.04)),
        )
        return [
            GeocodeCandidate(
                place_id=f"fixture:geo:{cleaned.lower()}",
                provider=self.name,
                name=f"Synthetic Result for {cleaned}",
                formatted_address=f"{cleaned}, Synthetic Test Region",
                location=pt,
                attribution=self.attribution,
            )
        ][:limit]

    async def reverse_geocode(self, point: GeoPoint) -> GeocodeCandidate | None:
        return GeocodeCandidate(
            place_id="fixture:geo:reverse",
            provider=self.name,
            name="Synthetic Test Location",
            formatted_address="Synthetic Test Road",
            location=point,
            attribution=self.attribution,
        )

