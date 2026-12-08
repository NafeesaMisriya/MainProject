"""Ranking, dismissal suppression, diversity control, and stable ordering."""

from app.schemas.recommendation import RecommendationItem


class RankingService:
    """Applies dismissal filtering, category diversity caps, and stable tie-breaking."""

    def rank(
        self,
        items: list[RecommendationItem],
        dismissed_place_ids: set[str] | None = None,
        limit: int = 15,
        enforce_diversity: bool = True,
        max_per_category_in_top: int = 3,
    ) -> list[RecommendationItem]:
        """Return stably ordered, diverse recommendations with dismissed places suppressed."""
        dismissed = dismissed_place_ids or set()
        eligible = [item for item in items if item.place.place_id not in dismissed]

        # Stable deterministic sort: higher score -> shorter distance -> place_id
        eligible.sort(
            key=lambda it: (
                -it.score,
                it.place.distance_meters
                if it.place.distance_meters is not None
                else float("inf"),
                it.place.place_id,
            )
        )

        if not enforce_diversity or len(eligible) <= max_per_category_in_top:
            return eligible[:limit]

        primary_band: list[RecommendationItem] = []
        overflow: list[RecommendationItem] = []
        category_counts: dict[str, int] = {}

        for item in eligible:
            cat = item.place.category.strip().lower()
            count = category_counts.get(cat, 0)
            if count < max_per_category_in_top:
                primary_band.append(item)
                category_counts[cat] = count + 1
            else:
                overflow.append(item)

        combined = primary_band + overflow
        return combined[:limit]

