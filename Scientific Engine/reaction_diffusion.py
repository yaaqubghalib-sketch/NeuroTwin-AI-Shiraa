"""Standalone Reaction-Diffusion + Logistic Proliferation PDE Solver (physical units mm, day).

Completely independent from Legacy Reference. Enforces strict NIfTI 3D affine, spacing,
and orientation geometry across TC, brain_support, and optional T1 volumes (R05, R11).
"""
from __future__ import annotations

from dataclasses import dataclass
import nibabel as nib
import numpy as np


@dataclass(frozen=True)
class GridPrepared:
    tc: np.ndarray
    support: np.ndarray
    affine: np.ndarray
    spacing: np.ndarray
    crop_start: np.ndarray
    t1_crop: np.ndarray | None = None

    @property
    def voxel_mm3(self) -> float:
        return float(abs(np.linalg.det(self.affine[:3, :3])))

    @property
    def tc_center(self) -> np.ndarray:
        return np.argwhere(self.tc).mean(axis=0)

    def offsets2_mm(self) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
        c = self.tc_center
        return tuple(
            ((v - ci) * float(si)) ** 2
            for v, ci, si in zip(np.ogrid[tuple(slice(0, n) for n in self.tc.shape)], c, self.spacing)
        )


def validate_nifti_geometry(
    img: nib.spatialimages.SpatialImage,
    name: str,
    expected_shape: tuple[int, ...] | None = None,
    expected_affine: np.ndarray | None = None,
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Validate 3D NIfTI shape, orthogonal RAS/non-sheared affine, spacing, and finite voxels."""
    if len(img.shape) != 3:
        raise ValueError(f"{name}: expected 3D NIfTI volume, got shape {img.shape}")
    aff = np.asarray(img.affine, dtype=np.float64)
    if aff.shape != (4, 4) or not np.isfinite(aff).all():
        raise ValueError(f"{name}: non-finite or invalid 4x4 affine")
    if not np.allclose(aff[3], [0.0, 0.0, 0.0, 1.0], atol=1e-6, rtol=0):
        raise ValueError(f"{name}: invalid homogeneous affine row")
    vox = nib.affines.voxel_sizes(aff)
    if not np.all(np.isfinite(vox)) or np.any(vox <= 0):
        raise ValueError(f"{name}: invalid voxel spacing {vox}")
    basis = aff[:3, :3] / vox
    if not np.allclose(basis.T @ basis, np.eye(3), atol=1e-5, rtol=0):
        raise ValueError(f"{name}: sheared/non-orthogonal affine is unsupported")
    if expected_shape is not None and tuple(img.shape) != tuple(expected_shape):
        raise ValueError(f"{name}: shape mismatch {img.shape} != {expected_shape}")
    if expected_affine is not None and not np.allclose(aff, expected_affine, atol=1e-4, rtol=0):
        raise ValueError(f"{name}: affine header mismatch against TC reference grid")
    data = np.asanyarray(img.dataobj)
    if not np.isfinite(data).all():
        raise ValueError(f"{name}: volume contains NaN or Inf values")
    return data, aff, vox


def prepare_roi(
    tc: np.ndarray,
    support: np.ndarray,
    affine: np.ndarray,
    spacing: np.ndarray,
    margin_mm: float = 20.0,
    t1_volume: np.ndarray | None = None,
) -> GridPrepared:
    """Crop tightly around TC with safety margin while validating geometry & support containment."""
    tc_b = np.asarray(tc, dtype=bool)
    sup_b = np.asarray(support, dtype=bool)
    if tc_b.ndim != 3 or sup_b.shape != tc_b.shape:
        raise ValueError("TC and support must be matching 3D masks")
    if not tc_b.any() or not sup_b.any():
        raise ValueError("Empty TC or brain support mask")
    if np.any(tc_b & ~sup_b):
        raise ValueError("TC mask extends outside brain support")
    if not np.isfinite(margin_mm) or margin_mm < 0:
        raise ValueError("Invalid margin_mm")
    spacing_arr = np.asarray(spacing, dtype=np.float64)
    if spacing_arr.shape != (3,) or not np.isfinite(spacing_arr).all() or np.any(spacing_arr <= 0):
        raise ValueError("Invalid spacing")

    if t1_volume is not None:
        t1_arr = np.asarray(t1_volume, dtype=np.float32)
        if t1_arr.shape != tc_b.shape or not np.isfinite(t1_arr).all():
            raise ValueError("T1 volume shape mismatch or non-finite values")
    else:
        t1_arr = None

    pos = np.argwhere(tc_b)
    pad = np.ceil(margin_mm / spacing_arr).astype(int)
    lo = np.maximum(pos.min(axis=0) - pad, 0)
    hi = np.minimum(pos.max(axis=0) + 1 + pad, tc_b.shape)
    crop = tuple(slice(a, b) for a, b in zip(lo, hi))

    cropped_aff = np.array(affine, dtype=np.float64, copy=True)
    cropped_aff[:3, 3] = (affine[:3, :3] @ lo) + affine[:3, 3]
    t1_c = t1_arr[crop].copy() if t1_arr is not None else None
    return GridPrepared(tc_b[crop].copy(), sup_b[crop].copy(), cropped_aff, spacing_arr, lo, t1_c)


class ConservativeFlux:
    """Two-point finite-volume conservative flux div(D(x) grad c) with No-Flux Neumann boundaries."""

    def __init__(self, domain: np.ndarray, spacing: np.ndarray, diffusivity_field: np.ndarray):
        d = np.asarray(diffusivity_field, dtype=np.float32)
        if d.shape != domain.shape or np.any(d[domain] < 0) or not np.isfinite(d).all():
            raise ValueError("Invalid diffusivity field")
        self.faces = []
        for axis, step in enumerate(spacing):
            left = [slice(None)] * 3
            right = left.copy()
            left[axis], right[axis] = slice(None, -1), slice(1, None)
            a, b = tuple(left), tuple(right)
            active = domain[a] & domain[b]
            da, db = d[a], d[b]
            denom = da + db
            d_face = np.where(active & (denom > 0), (2.0 * da * db) / np.maximum(denom, 1e-12), 0.0).astype(np.float32)
            self.faces.append((a, b, d_face / float(step ** 2)))

    def __call__(self, field: np.ndarray) -> np.ndarray:
        upd = np.zeros_like(field, dtype=np.float32)
        for a, b, coeff in self.faces:
            flow = (field[b] - field[a]) * coeff
            upd[a] += flow
            upd[b] -= flow
        return upd


def build_diffusivity_field(
    support: np.ndarray,
    t1_crop: np.ndarray | None = None,
    d_scalar: float = 0.06,
    d_white_matter: float = 0.08,
    d_grey_matter: float = 0.02,
    use_tissue_diffusion: bool = True,
) -> tuple[np.ndarray, str]:
    """Return D(x) (mm^2/day). Uses median T1 intensity heuristic when T1 is provided."""
    sup = np.asarray(support, dtype=bool)
    out = np.zeros(sup.shape, dtype=np.float32)
    if not use_tissue_diffusion or t1_crop is None:
        out[sup] = float(d_scalar)
        return out, "UNIFORM_SCALAR_EXPLORATORY"
    vals = t1_crop[sup]
    vals = vals[np.isfinite(vals) & (vals > 0)]
    if vals.size < 16:
        out[sup] = float(d_scalar)
        return out, "UNIFORM_SCALAR_FALLBACK"
    med = float(np.median(vals))
    out[sup] = float(d_grey_matter)
    out[sup & (t1_crop >= med)] = float(d_white_matter)
    return out, "TISSUE_DEPENDENT_T1_MEDIAN_HEURISTIC_EXPLORATORY"
