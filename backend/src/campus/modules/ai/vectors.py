"""Storage helpers shared by catalogue and listing vector indexes."""

from collections.abc import Sequence
from math import hypot, isfinite

from campus.core.config import Settings

# Normalized, zero-padded half vectors support up to 3072 model dimensions.
INDEX_DIMENSIONS = 3072


def embedding_model(settings: Settings) -> str:
    return settings.ai_embedding_model.strip() if settings.ai_model.strip() else ""


def index_vector(vector: Sequence[float]) -> list[float] | None:
    if not 0 < len(vector) <= INDEX_DIMENSIONS:
        return None
    norm = hypot(*vector)
    if not isfinite(norm) or norm == 0:
        return None
    return [value / norm for value in vector] + [0.0] * (INDEX_DIMENSIONS - len(vector))
