"""OpenRouteService (ORS) Routing adapter (card-free zero-cost primary)."""

import httpx

from app.schemas.common import GeoPoint
from app.schemas.route import RoutePlan, RouteStep
from app.services.providers.base import (
    ProviderConfigError,
    ProviderQuotaExceededError,
    ProviderUnavailableError,
    RoutingProvider,
)

ORS_DIRECTIONS_BASE_URL = "https://api.openrouteservice.org/v2/directions"
ORS_ATTRIBUTION = "© openrouteservice by HeiGIT | Data © OpenStreetMap contributors"


class OpenRouteServiceRoutingProvider(RoutingProvider):
    """RoutingProvider backed by OpenRouteService v2 GeoJSON directions."""

    name = "ors"
    attribution = ORS_ATTRIBUTION

    def __init__(
        self,
        api_key: str | None,
        http_client: httpx.AsyncClient | None = None,
    ) -> None:
        self._api_key = api_key.strip() if api_key else None
        self._client = http_client

    def _require_key(self) -> str:
        if not self._api_key:
            raise ProviderConfigError("ORS_API_KEY is not configured.")
        return self._api_key

    async def compute_route(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        profile: str = "driving-car",
    ) -> RoutePlan:
        api_key = self._require_key()
        waypoints = [origin, *(intermediates or []), destination]
        if len(waypoints) > 50:
            raise ProviderUnavailableError("ORS supports at most 50 total waypoints.")

        coordinates = [[pt.longitude, pt.latitude] for pt in waypoints]
        url = f"{ORS_DIRECTIONS_BASE_URL}/{profile}/geojson"
        headers = {
            "Authorization": api_key,
            "Content-Type": "application/json",
        }
        payload = {"coordinates": coordinates, "instructions": True}

        try:
            if self._client is not None:
                response = await self._client.post(
                    url, json=payload, headers=headers, timeout=15.0
                )
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    response = await client.post(url, json=payload, headers=headers)
        except httpx.HTTPError as exc:
            raise ProviderUnavailableError(
                f"ORS routing request failed: {type(exc).__name__}"
            ) from exc

        if response.status_code == 429:
            raise ProviderQuotaExceededError("ORS rate or daily quota exceeded.")
        if response.status_code >= 400:
            raise ProviderUnavailableError(
                f"ORS routing returned HTTP {response.status_code}."
            )

        return self._normalize_geojson(response.json())

    def _normalize_geojson(self, data: dict) -> RoutePlan:
        features = data.get("features") or []
        if not features:
            raise ProviderUnavailableError("ORS returned no route features.")
        feature = features[0]
        coords = (feature.get("geometry") or {}).get("coordinates") or []
        points = [
            GeoPoint(latitude=float(c[1]), longitude=float(c[0]))
            for c in coords
            if len(c) >= 2
        ]

        props = feature.get("properties") or {}
        summary = props.get("summary") or {}
        steps: list[RouteStep] = []
        for segment in props.get("segments") or []:
            for step in segment.get("steps") or []:
                instruction = step.get("instruction") or "Continue"
                steps.append(
                    RouteStep(
                        instruction=str(instruction),
                        distance_meters=float(step.get("distance") or 0.0),
                        duration_seconds=float(step.get("duration") or 0.0),
                        maneuver_type=(
                            str(step["type"]) if step.get("type") is not None else None
                        ),
                    )
                )

        return RoutePlan(
            provider=self.name,
            encoded_polyline=None,
            geometry_points=points,
            distance_meters=float(summary.get("distance") or 0.0),
            duration_seconds=float(summary.get("duration") or 0.0),
            steps=steps,
            attribution=self.attribution,
            is_advisory=True,
        )

