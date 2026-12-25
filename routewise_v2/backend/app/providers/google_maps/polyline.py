"""Polyline encoding/decoding, domain-guarded Haversine, and planar route projection."""

from __future__ import annotations

import math
from collections.abc import Sequence

from app.providers.google_maps.models import LatLngPoint

EARTH_RADIUS_METERS = 6_371_008.8


def decode_polyline(encoded: str) -> list[LatLngPoint]:
    """Decode a Google standard encoded polyline (precision 1e-5)."""
    points: list[LatLngPoint] = []
    index = 0
    lat = 0
    lng = 0
    length = len(encoded)

    while index < length:
        shift = 0
        result = 0
        while index < length:
            byte = ord(encoded[index]) - 63
            index += 1
            result |= (byte & 0x1F) << shift
            shift += 5
            if byte < 0x20:
                break
        delta_lat = ~(result >> 1) if (result & 1) else (result >> 1)
        lat += delta_lat

        shift = 0
        result = 0
        while index < length:
            byte = ord(encoded[index]) - 63
            index += 1
            result |= (byte & 0x1F) << shift
            shift += 5
            if byte < 0x20:
                break
        delta_lng = ~(result >> 1) if (result & 1) else (result >> 1)
        lng += delta_lng

        lat_f = max(-90.0, min(90.0, lat / 1e5))
        lng_f = max(-180.0, min(180.0, lng / 1e5))
        points.append(LatLngPoint(latitude=lat_f, longitude=lng_f))

    return points


def encode_polyline(points: Sequence[LatLngPoint]) -> str:
    """Encode WGS84 coordinates into Google's standard encoded polyline format."""

    def _encode_value(value: int) -> str:
        val = ~(value << 1) if value < 0 else (value << 1)
        chunks: list[str] = []
        while val >= 0x20:
            chunks.append(chr((0x20 | (val & 0x1F)) + 63))
            val >>= 5
        chunks.append(chr(val + 63))
        return "".join(chunks)

    output: list[str] = []
    prev_lat = 0
    prev_lng = 0
    for pt in points:
        lat_i = round(pt.latitude * 1e5)
        lng_i = round(pt.longitude * 1e5)
        output.append(_encode_value(lat_i - prev_lat))
        output.append(_encode_value(lng_i - prev_lng))
        prev_lat = lat_i
        prev_lng = lng_i
    return "".join(output)


def haversine_meters(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Domain-guarded spherical Haversine distance in meters (Eq. B.4)."""
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lambda = math.radians(lng2 - lng1)
    a = math.sin(d_phi / 2.0) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(d_lambda / 2.0) ** 2
    a_clamped = max(0.0, min(1.0, a))
    return 2.0 * EARTH_RADIUS_METERS * math.asin(math.sqrt(a_clamped))


def bearing_degrees(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Initial compass bearing in [0, 360) from point 1 to point 2."""
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    d_lambda = math.radians(lng2 - lng1)
    y = math.sin(d_lambda) * math.cos(phi2)
    x = math.cos(phi1) * math.sin(phi2) - math.sin(phi1) * math.cos(phi2) * math.cos(d_lambda)
    return (math.degrees(math.atan2(y, x)) + 360.0) % 360.0


def project_point_onto_polyline(
    point_lat: float,
    point_lng: float,
    polyline: Sequence[LatLngPoint],
) -> tuple[float, float, float]:
    """Project a WGS84 point onto a route polyline via local planar projection.

    Returns `(perpendicular_distance_m, chainage_s_m, total_polyline_length_m)`.
    """
    if not polyline:
        return (float("inf"), 0.0, 0.0)
    if len(polyline) == 1:
        dist = haversine_meters(point_lat, point_lng, polyline[0].latitude, polyline[0].longitude)
        return (dist, 0.0, 0.0)

    ref_lat_rad = math.radians(point_lat)
    ref_lng_rad = math.radians(point_lng)
    cos_ref = math.cos(ref_lat_rad)

    def _to_xy(lat: float, lng: float) -> tuple[float, float]:
        x = EARTH_RADIUS_METERS * (math.radians(lng) - ref_lng_rad) * cos_ref
        y = EARTH_RADIUS_METERS * (math.radians(lat) - ref_lat_rad)
        return x, y

    px, py = 0.0, 0.0
    best_perp = float("inf")
    best_s = 0.0
    cumulative = 0.0

    for i in range(len(polyline) - 1):
        a = polyline[i]
        b = polyline[i + 1]
        ax, ay = _to_xy(a.latitude, a.longitude)
        bx, by = _to_xy(b.latitude, b.longitude)
        dx = bx - ax
        dy = by - ay
        seg_len_sq = dx * dx + dy * dy
        seg_len = math.sqrt(seg_len_sq)

        if seg_len_sq <= 1e-9:
            t = 0.0
        else:
            t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / seg_len_sq))

        proj_x = ax + t * dx
        proj_y = ay + t * dy
        perp = math.hypot(px - proj_x, py - proj_y)
        if perp < best_perp:
            best_perp = perp
            best_s = cumulative + t * seg_len

        cumulative += seg_len

    return (best_perp, best_s, cumulative)


def sample_polyline_ahead(
    polyline: Sequence[LatLngPoint],
    user_chainage_m: float,
    *,
    max_samples: int = 4,
    max_lookahead_m: float = 25_000.0,
) -> list[LatLngPoint]:
    """Sample up to `max_samples` points along the remaining route ahead of the user."""
    if not polyline:
        return []
    if len(polyline) == 1:
        return [polyline[0]]

    # Build cumulative distance array
    cum: list[float] = [0.0]
    for i in range(len(polyline) - 1):
        seg = haversine_meters(
            polyline[i].latitude,
            polyline[i].longitude,
            polyline[i + 1].latitude,
            polyline[i + 1].longitude,
        )
        cum.append(cum[-1] + seg)

    total = cum[-1]
    start_s = max(0.0, min(user_chainage_m, total))
    end_s = min(total, start_s + max_lookahead_m)
    span = max(0.0, end_s - start_s)
    if span <= 1.0 or max_samples <= 1:
        return [_interpolate_at_chainage(polyline, cum, start_s)]

    step = span / max(1, max_samples - 1)
    return [
        _interpolate_at_chainage(polyline, cum, min(end_s, start_s + i * step))
        for i in range(max_samples)
    ]


def _interpolate_at_chainage(
    polyline: Sequence[LatLngPoint],
    cum: Sequence[float],
    target_s: float,
) -> LatLngPoint:
    if target_s <= 0.0:
        return polyline[0]
    if target_s >= cum[-1]:
        return polyline[-1]
    for i in range(len(polyline) - 1):
        if cum[i] <= target_s <= cum[i + 1]:
            seg = cum[i + 1] - cum[i]
            frac = 0.0 if seg <= 1e-9 else (target_s - cum[i]) / seg
            lat = polyline[i].latitude + frac * (polyline[i + 1].latitude - polyline[i].latitude)
            lng = polyline[i].longitude + frac * (polyline[i + 1].longitude - polyline[i].longitude)
            return LatLngPoint(latitude=lat, longitude=lng)
    return polyline[-1]
