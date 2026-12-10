"""OpenRouteService (ORS) Routing adapter (card-free zero-cost primary)."""

import httpx

from app.schemas.common import GeoPoint
from app.schemas.route import RouteOptions, RoutePlan, RouteStep
from app.services.providers.base import (
    ProviderConfigError,
    ProviderQuotaExceededError,
    ProviderUnavailableError,
    RoutingProvider,
    haversine_meters,
)

ORS_DIRECTIONS_BASE_URL = "https://api.heigit.org/openrouteservice/v2/directions"
ORS_ATTRIBUTION = "© openrouteservice by HeiGIT | Data © OpenStreetMap contributors"
# ORS enforces ~100 km straight-line limit for alternative_routes requests.
ORS_MAX_ALTERNATIVES_DISTANCE_METERS = 95_000.0


def _compute_complexity_score(
    distance_meters: float,
    maneuver_count: int,
    unpaved_fraction: float = 0.0,
) -> float:
    """Lower score = easier route (fewer turns/km, less unpaved road)."""
    km = max(distance_meters / 1000.0, 0.5)
    turns_per_km = maneuver_count / km
    return round(turns_per_km * 1.0 + unpaved_fraction * 5.0, 3)


def _extract_ors_extra_flags(extras: dict) -> tuple[bool | None, bool | None, float]:
    """Parse ORS extra_info (tollways, waycategory, surface) honestly."""
    has_tolls: bool | None = None
    tollways = (extras.get("tollways") or {}).get("summary")
    if isinstance(tollways, list) and tollways:
        has_tolls = any(
            int(item.get("value", 0)) == 1 and float(item.get("distance", 0.0)) > 0
            for item in tollways
            if isinstance(item, dict)
        )

    has_highways: bool | None = None
    waycat = (extras.get("waycategory") or {}).get("summary")
    if isinstance(waycat, list) and waycat:
        # ORS waycategory bitmask: bit 0 (1) = highway
        has_highways = any(
            (int(item.get("value", 0)) & 1) == 1
            and float(item.get("distance", 0.0)) > 0
            for item in waycat
            if isinstance(item, dict)
        )

    unpaved_fraction = 0.0
    surface = (extras.get("surface") or {}).get("summary")
    if isinstance(surface, list) and surface:
        # ORS surface codes >= 4 are generally unpaved/gravel/dirt/sand
        total_pct = sum(
            float(item.get("amount", 0.0))
            for item in surface
            if isinstance(item, dict)
        )
        unpaved_pct = sum(
            float(item.get("amount", 0.0))
            for item in surface
            if isinstance(item, dict) and int(item.get("value", 0)) >= 4
        )
        if total_pct > 0:
            unpaved_fraction = max(0.0, min(1.0, unpaved_pct / total_pct))

    return has_tolls, has_highways, unpaved_fraction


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
        options: RouteOptions | None = None,
    ) -> RoutePlan:
        single_opts = (
            options.model_copy(update={"include_alternatives": False})
            if options is not None
            else RouteOptions(include_alternatives=False)
        )
        routes = await self.compute_routes(
            origin=origin,
            destination=destination,
            intermediates=intermediates,
            profile=profile,
            options=single_opts,
        )
        return routes[0]

    async def compute_routes(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        profile: str = "driving-car",
        options: RouteOptions | None = None,
    ) -> list[RoutePlan]:
        api_key = self._require_key()
        opts = options or RouteOptions(include_alternatives=False)
        waypoints = [origin, *(intermediates or []), destination]
        if len(waypoints) > 50:
            raise ProviderUnavailableError("ORS supports at most 50 total waypoints.")

        coordinates = [[pt.longitude, pt.latitude] for pt in waypoints]
        url = f"{ORS_DIRECTIONS_BASE_URL}/{profile}/geojson"
        headers = {
            "Authorization": api_key,
            "Content-Type": "application/json",
        }
        ors_pref = (
            "shortest"
            if opts.preference == "shortest"
            else ("recommended" if opts.preference == "easiest" else "fastest")
        )
        payload: dict[str, object] = {
            "coordinates": coordinates,
            "instructions": True,
            "preference": ors_pref,
            "extra_info": ["tollways", "waycategory", "surface"],
        }

        avoid_features: list[str] = []
        if opts.avoid_tolls:
            avoid_features.append("tollways")
        if opts.avoid_highways:
            avoid_features.append("highways")
        if opts.avoid_ferries:
            avoid_features.append("ferries")
        if avoid_features:
            payload["options"] = {"avoid_features": avoid_features}

        straight_m = haversine_meters(origin, destination)
        if (
            opts.include_alternatives
            and not intermediates
            and straight_m <= ORS_MAX_ALTERNATIVES_DISTANCE_METERS
        ):
            payload["alternative_routes"] = {
                "target_count": 3,
                "share_factor": 0.6,
                "weight_factor": 1.4,
            }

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

        return self._normalize_geojson_routes(response.json())

    def _normalize_geojson_routes(self, data: dict) -> list[RoutePlan]:
        features = data.get("features") or []
        if not features:
            raise ProviderUnavailableError("ORS returned no route features.")

        plans: list[RoutePlan] = []
        for idx, feature in enumerate(features):
            coords = (feature.get("geometry") or {}).get("coordinates") or []
            points = [
                GeoPoint(latitude=float(c[1]), longitude=float(c[0]))
                for c in coords
                if len(c) >= 2
            ]

            props = feature.get("properties") or {}
            summary = props.get("summary") or {}
            extras = props.get("extras") or {}
            has_tolls, has_highways, unpaved_frac = _extract_ors_extra_flags(extras)

            steps: list[RouteStep] = []
            for segment in props.get("segments") or []:
                for step in segment.get("steps") or []:
                    instruction = step.get("instruction") or "Continue"
                    wp = step.get("way_points")
                    start_idx = int(wp[0]) if isinstance(wp, list) and len(wp) >= 1 else None
                    end_idx = int(wp[1]) if isinstance(wp, list) and len(wp) >= 2 else None
                    raw_name = step.get("name")
                    road_name = (
                        str(raw_name).strip()
                        if isinstance(raw_name, str) and raw_name.strip() not in {"", "-"}
                        else None
                    )
                    steps.append(
                        RouteStep(
                            instruction=str(instruction),
                            distance_meters=float(step.get("distance") or 0.0),
                            duration_seconds=float(step.get("duration") or 0.0),
                            maneuver_type=(
                                str(step["type"]) if step.get("type") is not None else None
                            ),
                            road_name=road_name,
                            start_point_index=start_idx,
                            end_point_index=end_idx,
                        )
                    )

            dist_m = float(summary.get("distance") or 0.0)
            dur_s = float(summary.get("duration") or 0.0)
            maneuver_count = len(steps)
            complexity = _compute_complexity_score(dist_m, maneuver_count, unpaved_frac)

            plans.append(
                RoutePlan(
                    route_id=f"ors-{idx}",
                    label="Primary" if idx == 0 else f"Alternative {idx}",
                    provider=self.name,
                    encoded_polyline=None,
                    geometry_points=points,
                    distance_meters=dist_m,
                    duration_seconds=dur_s,
                    steps=steps,
                    has_tolls=has_tolls,
                    has_highways=has_highways,
                    maneuver_count=maneuver_count,
                    complexity_score=complexity,
                    traffic_data_source="static_estimate",
                    attribution=self.attribution,
                    is_advisory=True,
                )
            )
        return plans

