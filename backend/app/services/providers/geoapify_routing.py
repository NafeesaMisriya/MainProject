"""Geoapify Routing adapter (zero-cost card-free fallback supporting less_maneuvers & approximated traffic)."""

import httpx

from app.schemas.common import GeoPoint
from app.schemas.route import RouteOptions, RoutePlan, RouteStep
from app.services.providers.base import (
    ProviderConfigError,
    ProviderQuotaExceededError,
    ProviderUnavailableError,
    RoutingProvider,
)

GEOAPIFY_ROUTING_URL = "https://api.geoapify.com/v1/routing"
GEOAPIFY_ROUTING_ATTRIBUTION = "Powered by Geoapify | Data © OpenStreetMap contributors"


class GeoapifyRoutingProvider(RoutingProvider):
    """RoutingProvider backed by Geoapify Routing API v1 (card-free fallback)."""

    name = "geoapify"
    attribution = GEOAPIFY_ROUTING_ATTRIBUTION

    def __init__(
        self,
        api_key: str | None,
        http_client: httpx.AsyncClient | None = None,
    ) -> None:
        self._api_key = api_key.strip() if api_key else None
        self._client = http_client

    def _require_key(self) -> str:
        if not self._api_key:
            raise ProviderConfigError("GEOAPIFY_API_KEY is not configured.")
        return self._api_key

    async def compute_route(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        profile: str = "driving-car",
        options: RouteOptions | None = None,
    ) -> RoutePlan:
        api_key = self._require_key()
        opts = options or RouteOptions(include_alternatives=False)
        waypoints = [origin, *(intermediates or []), destination]
        wp_str = "|".join(f"{pt.latitude},{pt.longitude}" for pt in waypoints)

        route_type = (
            "short"
            if opts.preference == "shortest"
            else ("less_maneuvers" if opts.preference == "easiest" else "balanced")
        )
        avoids: list[str] = []
        if opts.avoid_tolls:
            avoids.append("tolls")
        if opts.avoid_highways:
            avoids.append("highways")
        if opts.avoid_ferries:
            avoids.append("ferries")

        params: dict[str, str] = {
            "waypoints": wp_str,
            "mode": "drive",
            "type": route_type,
            "traffic": "approximated",
            "details": "instruction_details",
            "apiKey": api_key,
        }
        if avoids:
            params["avoid"] = "|".join(avoids)

        try:
            if self._client is not None:
                response = await self._client.get(
                    GEOAPIFY_ROUTING_URL, params=params, timeout=15.0
                )
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    response = await client.get(GEOAPIFY_ROUTING_URL, params=params)
        except httpx.HTTPError as exc:
            raise ProviderUnavailableError(
                f"Geoapify routing request failed: {type(exc).__name__}"
            ) from exc

        if response.status_code == 429:
            raise ProviderQuotaExceededError("Geoapify routing quota exceeded.")
        if response.status_code >= 400:
            raise ProviderUnavailableError(
                f"Geoapify routing returned HTTP {response.status_code}."
            )

        return self._normalize_response(response.json(), opts.preference)

    def _normalize_response(self, data: dict, preference: str) -> RoutePlan:
        features = data.get("features") or []
        if not features:
            raise ProviderUnavailableError("Geoapify returned no route features.")
        feature = features[0]
        geom = feature.get("geometry") or {}
        raw_coords = geom.get("coordinates") or []
        # Geoapify returns MultiLineString (list of leg coordinate arrays) or LineString
        flat_points: list[GeoPoint] = []
        if geom.get("type") == "MultiLineString":
            for leg_coords in raw_coords:
                for c in leg_coords:
                    if len(c) >= 2:
                        flat_points.append(
                            GeoPoint(latitude=float(c[1]), longitude=float(c[0]))
                        )
        else:
            for c in raw_coords:
                if len(c) >= 2:
                    flat_points.append(
                        GeoPoint(latitude=float(c[1]), longitude=float(c[0]))
                    )

        props = feature.get("properties") or {}
        steps: list[RouteStep] = []
        for leg in props.get("legs") or []:
            for step in leg.get("steps") or []:
                instr = (step.get("instruction") or {}).get("text") or "Continue"
                steps.append(
                    RouteStep(
                        instruction=str(instr),
                        distance_meters=float(step.get("distance") or 0.0),
                        duration_seconds=float(step.get("time") or 0.0),
                        maneuver_type=(
                            str((step.get("instruction") or {}).get("type"))
                            if (step.get("instruction") or {}).get("type") is not None
                            else None
                        ),
                        start_point_index=(
                            int(step["from_index"])
                            if step.get("from_index") is not None
                            else None
                        ),
                        end_point_index=(
                            int(step["to_index"])
                            if step.get("to_index") is not None
                            else None
                        ),
                    )
                )

        dist_m = float(props.get("distance") or 0.0)
        dur_s = float(props.get("time") or 0.0)
        km = max(dist_m / 1000.0, 0.5)
        complexity = round(len(steps) / km, 3)

        return RoutePlan(
            route_id="geoapify-0",
            label="Easiest (fewer turns)" if preference == "easiest" else "Primary",
            provider=self.name,
            encoded_polyline=None,
            geometry_points=flat_points,
            distance_meters=dist_m,
            duration_seconds=dur_s,
            steps=steps,
            has_tolls=bool(props["toll"]) if "toll" in props else None,
            has_highways=None,
            maneuver_count=len(steps),
            complexity_score=complexity,
            traffic_data_source="approximated",
            attribution=self.attribution,
            is_advisory=True,
        )

