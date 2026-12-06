"""Anatomical / ellipsoidal surgical resection with optional persistent resection cavity."""
from __future__ import annotations

import numpy as np


def build_resection_mask(
    offsets2_mm: tuple[np.ndarray, np.ndarray, np.ndarray],
    domain: np.ndarray,
    radius_mm: float = 10.0,
    axis_scale: tuple[float, float, float] = (1.0, 1.0, 1.0),
    anatomical_mask: np.ndarray | None = None,
) -> np.ndarray:
    """Build resection boolean mask inside brain domain."""
    if anatomical_mask is not None:
        rx = np.asarray(anatomical_mask, dtype=bool)
        if rx.shape != domain.shape:
            raise ValueError("Resection mask shape mismatch")
        return rx & domain
    r2_scaled = sum(d2 / (float(radius_mm) * float(ax)) ** 2 for d2, ax in zip(offsets2_mm, axis_scale))
    return (r2_scaled <= 1.0) & domain
