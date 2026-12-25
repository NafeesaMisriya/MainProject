"""Official Google Routes API client: Compute Routes, Route Matrix, and Exact Detours."""

from __future__ import annotations

import asyncio
from collections.abc import Sequence
from typing import Any

import httpx

from app.core.config import Settings
from app.core.errors import ExternalProviderError
from app.providers.google_maps.error_mapper import map_google_http_error
from app.providers.google_maps.field_masks import (
    ROUTES_MATRIX_BASIC,
    ROUTES_STANDARD,
    ROUTES_TRAFFIC,
    FieldMaskProfile,
    assert_safe_field_mask,
)
from app.providers.google_maps.models import (
    ExactDetourResult,
    LatLngPoint,
    NormalizedPlace,
    RouteAlternative,
    RouteMatrixElement,
    RouteStep,
)
from app.providers.google_maps.polyline import decode_polyline
from app.providers.google_maps.usage_tracker import ProviderUsageGuard

_COMPUTE_ROUTES_URL = "https://routes.googleapis.com/directions/v2:computeRoutes"
_COMPUTE_MATRIX_URL = "https://routes.googleapis.com/distanceMatrix/v2:computeRouteMatrix"
_TRANSIENT_STATUS_CODES = frozenset({408, 500, 502, 503, 504})


def parse_google_duration_seconds(raw: Any) -> int | None:
    """Parse Google Protobuf duration strings like `'1234s'` or `'12.5s'` into integer seconds."""
    if raw is None:
        return None
    if isinstance(raw, (int, float)):
        return max(0, int(round(raw)))
    if isinstance(raw, str):
        text = raw.strip()
        if text.endswith("s"):
            try:
                return max(0, int(round(float(text[:-1]))))
            except ValueError:
                return None
    return None


def _waypoint_payload(point: LatLngPoint) -> dict[str, Any]:
    return {
        "location": {
            "latLng": {
                "latitude": point.latitude,
                "longitude": point.longitude,
            }
        }
    }


class GoogleRoutesClient:
    """Async adapter for Google Routes API (`computeRoutes` + `computeRouteMatrix`)."""

    def __init__(
        self,
        settings: Settings,
        *,
        usage_guard: ProviderUsageGuard | None = None,
        http_client: httpx.AsyncClient | None = None,
        timeout_seconds: float = 15.0,
        max_retries: int = 1,
    ) -> None:
        self._settings = settings
        self._usage_guard = usage_guard or ProviderUsageGuard(settings)
        self._external_client = http_client
        self._timeout = timeout_seconds
        self._max_retries = max_retries

    def _require_api_key(self) -> str:
        if not self._settings.google_routes_enabled:
            raise ExternalProviderError(
                "Google Routes API is disabled by server configuration.",
                details={"provider": "google_routes", "disabled": True},
            )
        secret = self._settings.google_maps_backend_api_key
        key = secret.get_secret_value().strip() if secret is not None else ""
        if not key:
            raise ExternalProviderError(
                "Google Maps backend API key is not configured.",
                details={"provider": "google_routes", "missing_key": True},
            )
        return key

    async def _post(
        self,
        url: str,
        *,
        service: str,
        operation: str,
        profile: FieldMaskProfile,
        body: dict[str, Any],
        user_key: str,
        matrix_elements: int = 0,
    ) -> Any:
        api_key = self._require_api_key()
        safe_mask = assert_safe_field_mask(profile.mask)

        await self._usage_guard.assert_within_budget(
            service=service,
            operation=operation,
            sku_tier=profile.sku_tier,
            field_mask_profile=profile.name,
            user_key=user_key,
            request_count=1,
            matrix_elements=matrix_elements,
        )

        headers = {
            "X-Goog-Api-Key": api_key,
            "X-Goog-FieldMask": safe_mask,
            "Content-Type": "application/json",
        }

        last_exc: Exception | None = None
        for attempt in range(self._max_retries + 1):
            try:
                if self._external_client is not None:
                    response = await self._external_client.post(
                        url,
                        headers=headers,
                        json=body,
                        timeout=self._timeout,
                    )
                else:
                    async with httpx.AsyncClient(timeout=self._timeout) as client:
                        response = await client.post(url, headers=headers, json=body)

                if response.status_code == 200:
                    await self._usage_guard.record(
                        service=service,
                        operation=operation,
                        sku_tier=profile.sku_tier,
                        field_mask_profile=profile.name,
                        user_key=user_key,
                        request_count=1,
                        matrix_elements=matrix_elements,
                        status="ok",
                    )
                    return response.json()

                if response.status_code in _TRANSIENT_STATUS_CODES and attempt < self._max_retries:
                    await asyncio.sleep(0.25 * (attempt + 1))
                    continue

                mapped = map_google_http_error(
                    response,
                    service_name=service,
                    operation=operation,
                )
                await self._usage_guard.record(
                    service=service,
                    operation=operation,
                    sku_tier=profile.sku_tier,
                    field_mask_profile=profile.name,
                    user_key=user_key,
                    request_count=0,
                    matrix_elements=0,
                    status="error",
                    error_code=mapped.error_code,
                )
                raise mapped
            except httpx.TimeoutException as exc:
                last_exc = exc
                if attempt < self._max_retries:
                    await asyncio.sleep(0.25 * (attempt + 1))
                    continue
            except httpx.HTTPError as exc:
                last_exc = exc
                break

        await self._usage_guard.record(
            service=service,
            operation=operation,
            sku_tier=profile.sku_tier,
            field_mask_profile=profile.name,
            user_key=user_key,
            request_count=0,
            matrix_elements=0,
            status="error",
            error_code="network_error",
        )
        raise ExternalProviderError(
            "Unable to reach Google Routes API.",
            details={"provider": service, "operation": operation},
        ) from last_exc

    async def compute_routes(
        self,
        *,
        origin: LatLngPoint,
        destination: LatLngPoint,
        intermediates: Sequence[LatLngPoint] = (),
        compute_alternatives: bool = True,
        avoid_tolls: bool = False,
        avoid_highways: bool = False,
        traffic_aware: bool = False,
        user_key: str = "system",
    ) -> list[RouteAlternative]:
        """Compute driving routes and optional alternatives via `directions/v2:computeRoutes`."""
        profile = ROUTES_TRAFFIC if traffic_aware else ROUTES_STANDARD
        body: dict[str, Any] = {
            "origin": _waypoint_payload(origin),
            "destination": _waypoint_payload(destination),
            "travelMode": "DRIVE",
            "routingPreference": "TRAFFIC_AWARE" if traffic_aware else "TRAFFIC_UNAWARE",
            "computeAlternativeRoutes": bool(compute_alternatives and not intermediates),
            "units": "METRIC",
        }
        if intermediates:
            body["intermediates"] = [_waypoint_payload(pt) for pt in intermediates]
        if avoid_tolls or avoid_highways:
            body["routeModifiers"] = {
                "avoidTolls": avoid_tolls,
                "avoidHighways": avoid_highways,
            }

        data = await self._post(
            _COMPUTE_ROUTES_URL,
            service="google_routes",
            operation="compute_routes",
            profile=profile,
            body=body,
            user_key=user_key,
        )
        raw_routes = data.get("routes") if isinstance(data, dict) else None
        if not isinstance(raw_routes, list) or not raw_routes:
            return []

        alternatives: list[RouteAlternative] = []
        for idx, raw_route in enumerate(raw_routes):
            if not isinstance(raw_route, dict):
                continue
            polyline_obj = raw_route.get("polyline")
            encoded = (
                str(polyline_obj.get("encodedPolyline") or "").strip()
                if isinstance(polyline_obj, dict)
                else ""
            )
            if not encoded:
                continue
            points = decode_polyline(encoded)
            if len(points) < 2:
                continue

            distance_m = int(raw_route.get("distanceMeters") or 0)
            duration_s = parse_google_duration_seconds(raw_route.get("duration")) or 0
            static_s = parse_google_duration_seconds(raw_route.get("staticDuration"))
            steps = _parse_steps(raw_route.get("legs"))

            label = "Fastest route" if idx == 0 else f"Alternative {idx}"
            alternatives.append(
                RouteAlternative(
                    route_id=f"route_{idx}",
                    encoded_polyline=encoded,
                    points=points,
                    distance_meters=max(0, distance_m),
                    duration_seconds=max(0, duration_s),
                    static_duration_seconds=static_s,
                    steps=steps,
                    is_selected=(idx == 0),
                    summary_label=label,
                    traffic_data_source="live" if traffic_aware else "static",
                )
            )
        return alternatives

    async def compute_route_matrix(
        self,
        *,
        origins: Sequence[LatLngPoint],
        destinations: Sequence[LatLngPoint],
        traffic_aware: bool = False,
        user_key: str = "system",
    ) -> list[RouteMatrixElement]:
        """Compute origin-to-destination travel matrix with element-level error handling."""
        if not origins or not destinations:
            return []

        element_count = len(origins) * len(destinations)
        body: dict[str, Any] = {
            "origins": [{"waypoint": _waypoint_payload(pt)} for pt in origins],
            "destinations": [{"waypoint": _waypoint_payload(pt)} for pt in destinations],
            "travelMode": "DRIVE",
            "routingPreference": "TRAFFIC_AWARE" if traffic_aware else "TRAFFIC_UNAWARE",
            "units": "METRIC",
        }

        raw_elements = await self._post(
            _COMPUTE_MATRIX_URL,
            service="google_routes_matrix",
            operation="compute_route_matrix",
            profile=ROUTES_MATRIX_BASIC,
            body=body,
            user_key=user_key,
            matrix_elements=element_count,
        )
        if not isinstance(raw_elements, list):
            return []

        parsed: list[RouteMatrixElement] = []
        for item in raw_elements:
            if not isinstance(item, dict):
                continue
            origin_idx = int(item.get("originIndex", 0))
            dest_idx = int(item.get("destinationIndex", 0))
            condition = str(item.get("condition") or "ROUTE_NOT_FOUND")
            status_obj = item.get("status")
            status_code = int(status_obj.get("code", 0)) if isinstance(status_obj, dict) else 0
            status_msg = (
                str(status_obj.get("message"))
                if isinstance(status_obj, dict) and status_obj.get("message")
                else None
            )
            dist_raw = item.get("distanceMeters")
            dist = int(dist_raw) if isinstance(dist_raw, (int, float)) else None
            dur = parse_google_duration_seconds(item.get("duration"))
            ok = (
                status_code == 0
                and condition == "ROUTE_EXISTS"
                and dist is not None
                and dur is not None
            )
            parsed.append(
                RouteMatrixElement(
                    origin_index=origin_idx,
                    destination_index=dest_idx,
                    distance_meters=dist if ok else None,
                    duration_seconds=dur if ok else None,
                    condition=condition,
                    ok=ok,
                    error_message=None if ok else (status_msg or condition),
                )
            )
        return parsed

    async def compute_exact_detours(
        self,
        *,
        origin: LatLngPoint,
        destination: LatLngPoint,
        base_distance_meters: int,
        base_duration_seconds: int,
        candidates: Sequence[NormalizedPlace],
        max_matrix_candidates: int = 12,
        max_fallback_candidates: int = 3,
        user_key: str = "system",
    ) -> dict[str, ExactDetourResult]:
        """Compute exact road-network insertion detours: Δt(p) = t(o->p) + t(p->g) - t(o->g).

        Tries batched `computeRouteMatrix` first (`M <= 12`). If matrix access is not
        authorized on the current key (e.g., Google Maps Demo Key HTTP 403), falls back
        cleanly to bounded `computeRoutes(..., intermediates=[p])` (`M <= 3`) per ALG-5.
        """
        if not candidates:
            return {}

        if self._settings.google_route_matrix_enabled:
            matrix_batch = list(candidates[:max_matrix_candidates])
            candidate_points = [
                LatLngPoint(latitude=c.latitude, longitude=c.longitude) for c in matrix_batch
            ]

            try:
                leg_a = await self.compute_route_matrix(
                    origins=[origin],
                    destinations=candidate_points,
                    user_key=user_key,
                )
                leg_b = await self.compute_route_matrix(
                    origins=candidate_points,
                    destinations=[destination],
                    user_key=user_key,
                )
                by_dest_a = {el.destination_index: el for el in leg_a if el.origin_index == 0}
                by_orig_b = {el.origin_index: el for el in leg_b if el.destination_index == 0}

                results: dict[str, ExactDetourResult] = {}
                for idx, place in enumerate(matrix_batch):
                    el_a = by_dest_a.get(idx)
                    el_b = by_orig_b.get(idx)
                    if (
                        el_a is not None
                        and el_b is not None
                        and el_a.ok
                        and el_b.ok
                        and el_a.distance_meters is not None
                        and el_b.distance_meters is not None
                        and el_a.duration_seconds is not None
                        and el_b.duration_seconds is not None
                    ):
                        total_dist = el_a.distance_meters + el_b.distance_meters
                        total_dur = el_a.duration_seconds + el_b.duration_seconds
                        results[place.place_id] = ExactDetourResult(
                            place_id=place.place_id,
                            detour_distance_meters=max(0, total_dist - base_distance_meters),
                            detour_duration_seconds=max(0, total_dur - base_duration_seconds),
                            leg_to_place_seconds=el_a.duration_seconds,
                            method="route_matrix",
                        )
                return results
            except ExternalProviderError as exc:
                # Matrix unavailable/unauthorized on current key -> bounded computeRoutes fallback.
                if not (exc.details and exc.details.get("authorization_error")):
                    return {}

        # Bounded computeRoutes fallback (M <= 3 per ALG-5)
        fallback_batch = list(candidates[:max_fallback_candidates])
        results = {}
        for place in fallback_batch:
            try:
                via_routes = await self.compute_routes(
                    origin=origin,
                    destination=destination,
                    intermediates=[LatLngPoint(latitude=place.latitude, longitude=place.longitude)],
                    compute_alternatives=False,
                    user_key=user_key,
                )
                if not via_routes:
                    continue
                via = via_routes[0]
                results[place.place_id] = ExactDetourResult(
                    place_id=place.place_id,
                    detour_distance_meters=max(0, via.distance_meters - base_distance_meters),
                    detour_duration_seconds=max(0, via.duration_seconds - base_duration_seconds),
                    leg_to_place_seconds=None,
                    method="compute_routes_fallback",
                )
            except Exception:
                # Never fabricate detours on failure; candidate stays detour=None (LIST_ONLY).
                continue
        return results


def _parse_steps(raw_legs: Any) -> list[RouteStep]:
    if not isinstance(raw_legs, list):
        return []
    steps: list[RouteStep] = []
    for leg in raw_legs:
        if not isinstance(leg, dict):
            continue
        raw_steps = leg.get("steps")
        if not isinstance(raw_steps, list):
            continue
        for step in raw_steps:
            if not isinstance(step, dict):
                continue
            nav = step.get("navigationInstruction")
            instruction = ""
            maneuver: str | None = None
            if isinstance(nav, dict):
                instruction = str(nav.get("instructions") or "").strip()
                maneuver_raw = nav.get("maneuver")
                maneuver = str(maneuver_raw).strip() if isinstance(maneuver_raw, str) else None
            if not instruction:
                instruction = "Continue along the route"

            start_loc = _extract_lat_lng(step.get("startLocation"))
            end_loc = _extract_lat_lng(step.get("endLocation"))
            steps.append(
                RouteStep(
                    instruction=instruction,
                    maneuver=maneuver,
                    distance_meters=max(0, int(step.get("distanceMeters") or 0)),
                    duration_seconds=parse_google_duration_seconds(step.get("staticDuration")) or 0,
                    start_lat=start_loc[0] if start_loc else None,
                    start_lng=start_loc[1] if start_loc else None,
                    end_lat=end_loc[0] if end_loc else None,
                    end_lng=end_loc[1] if end_loc else None,
                )
            )
    return steps


def _extract_lat_lng(loc_obj: Any) -> tuple[float, float] | None:
    if not isinstance(loc_obj, dict):
        return None
    lat_lng = loc_obj.get("latLng")
    if not isinstance(lat_lng, dict):
        return None
    lat = lat_lng.get("latitude")
    lng = lat_lng.get("longitude")
    if isinstance(lat, (int, float)) and isinstance(lng, (int, float)):
        return (float(lat), float(lng))
    return None
