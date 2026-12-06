"""Reduced 1-compartment Temozolomide (TMZ) Pharmacokinetics & Emax Pharmacodynamics."""
from __future__ import annotations

import math


def pk_pd_step(concentration: float, dt_days: float, half_life_hours: float = 1.8, emax: float = 0.3, ec50: float = 0.5) -> tuple[float, float]:
    """Exact first-order decay (t_1/2 = 1.8 h FDA Temodar reference) and integrated Emax kill over dt_days."""
    if dt_days <= 0 or concentration <= 0:
        return float(max(0.0, concentration)), 0.0
    ke = math.log(2.0) / (half_life_hours / 24.0)
    residual = concentration * math.exp(-ke * dt_days)
    integrated = (emax / ke) * (math.log1p(concentration / ec50) - math.log1p(residual / ec50))
    return float(residual), float(integrated)


def instantaneous_pd_rate(concentration: float, emax: float = 0.3, ec50: float = 0.5) -> float:
    """Instantaneous PD effect rate (1/day)."""
    return float(emax * concentration / (ec50 + concentration)) if concentration > 0 else 0.0
