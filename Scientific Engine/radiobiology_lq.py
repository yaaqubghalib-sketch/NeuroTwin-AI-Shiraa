"""Linear-Quadratic (LQ) Radiobiology module for NEUOMA RC1.

P0 NOTICE (R01): External/recorded DICOM RTDOSE ingestion is DISABLED in RC1 due to
unverified slice Z-ordering, resampling, and DoseSummationType handling.
Only the synthetic exploratory Gaussian model dose is permitted.
"""
from __future__ import annotations

import numpy as np


DOSE_SOURCE_SYNTHETIC = "SYNTHETIC_GAUSSIAN_MODEL_DOSE_NOT_CLINICAL"


def lq_survival(dose_gy: np.ndarray, alpha: float = 0.2, beta: float = 0.025) -> np.ndarray:
    """Compute Linear-Quadratic surviving fraction S(D) = exp(-alpha*D - beta*D^2)."""
    d = np.maximum(0.0, np.asarray(dose_gy, dtype=np.float32))
    if not np.isfinite(d).all():
        raise ValueError("Dose array contains non-finite values")
    return np.exp(-float(alpha) * d - float(beta) * (d ** 2)).astype(np.float32)


def build_fraction_dose_field(
    offsets2_mm: tuple[np.ndarray, np.ndarray, np.ndarray],
    domain: np.ndarray,
    sigma_mm: float = 12.0,
    fraction_peak_gy: float = 1.0,
    external_rtdose_gy: np.ndarray | None = None,
) -> tuple[np.ndarray, str]:
    """Return synthetic 3D Gaussian model dose array (Gy) and provenance tag.

    Explicitly blocks external_rtdose_gy in RC1 per P0 finding R01.
    """
    if external_rtdose_gy is not None:
        raise PermissionError(
            "P0 DISABLED (R01): External/recorded RTDOSE ingestion is disabled in NEUOMA RC1 "
            "because DoseSummationType and slice geometry/resampling are unverified. "
            "Use synthetic exploratory Gaussian dose only."
        )
    r2 = offsets2_mm[0] + offsets2_mm[1] + offsets2_mm[2]
    gauss = np.exp(-r2 / (2.0 * float(sigma_mm) ** 2)).astype(np.float32)
    return (gauss * domain * float(fraction_peak_gy)).astype(np.float32), DOSE_SOURCE_SYNTHETIC
