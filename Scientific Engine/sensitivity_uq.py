"""Parameter Sensitivity Analysis and Segmentation Uncertainty Propagation Experiments (RC1 Portable)."""
from __future__ import annotations

import json
from pathlib import Path
import nibabel as nib
import numpy as np

from reaction_diffusion import validate_nifti_geometry
from scientific_engine import (
    DISCLAIMER,
    SimulationConfig,
    atomic_write_json,
    load_prepared_from_contract,
    resolve_release_path,
    simulate_trajectory,
)


def run_sensitivity_and_uq(case_entry: dict, out_dir: Path | None = None) -> dict:
    """Run OAT parameter sensitivity sweeps and SegResNet probability/entropy UQ propagation."""
    base_cfg = SimulationConfig(duration_days=10.0, dt_days=0.2, frame_count=5)
    prep, tc_aff = load_prepared_from_contract(case_entry, margin_mm=base_cfg.margin_mm)
    tc_full_shape = tuple(case_entry["shape"])

    sweeps = {
        "D": [0.03, 0.06, 0.12],
        "rho": [0.025, 0.045, 0.075],
        "alpha": [0.10, 0.20, 0.35],
        "emax": [0.15, 0.30, 0.50],
    }
    sensitivity_results = {}
    for pname, vals in sweeps.items():
        rows = []
        for v in vals:
            kw = {pname: v}
            if pname == "D":
                kw["use_tissue_diffusion"] = False
            cfg = SimulationConfig(duration_days=10.0, dt_days=0.2, frame_count=5, **kw)
            sim = simulate_trajectory(prep, cfg, "combined", collect_frames=False)
            rows.append({
                "value": v,
                "diffusivity_mode": sim["diffusivity_mode"],
                "final_occupancy_mm3": sim["series"][-1]["occupancy_mm3"],
                "final_density_integral_mm3": sim["series"][-1]["density_integral_mm3"],
            })
        sensitivity_results[pname] = rows

    pt_im = nib.as_closest_canonical(nib.load(str(resolve_release_path(case_entry["paths"]["prob_TC"]))))
    unc_im = nib.as_closest_canonical(nib.load(str(resolve_release_path(case_entry["paths"]["uncertainty_combined"]))))
    pt_full, _, _ = validate_nifti_geometry(pt_im, "prob_TC", expected_shape=tc_full_shape, expected_affine=tc_aff)
    unc_full, _, _ = validate_nifti_geometry(unc_im, "uncertainty_combined", expected_shape=tc_full_shape, expected_affine=tc_aff)

    crop = tuple(slice(a, b) for a, b in zip(prep.crop_start, prep.crop_start + np.array(prep.tc.shape)))
    pt_c = pt_full[crop].astype(np.float32)
    unc_c = unc_full[crop].astype(np.float32)

    ic_variants = {
        "low_high_confidence_core": (pt_c >= 0.70).astype(np.float32) * base_cfg.initial_proxy_scale,
        "nominal_tc_mask": prep.tc.astype(np.float32) * base_cfg.initial_proxy_scale,
        "high_uncertain_envelope": ((pt_c >= 0.35) | (prep.tc & (unc_c > 0))).astype(np.float32) * base_cfg.initial_proxy_scale,
    }
    uq_results = {}
    for label, ic in ic_variants.items():
        sim = simulate_trajectory(prep, base_cfg, "resection_combined", initial_field_override=ic, collect_frames=False)
        uq_results[label] = {
            "initial_voxels": int(np.count_nonzero(ic > 0)),
            "final_occupancy_mm3": sim["series"][-1]["occupancy_mm3"],
            "final_density_integral_mm3": sim["series"][-1]["density_integral_mm3"],
            "series": sim["series"],
        }

    report = {
        "case_id": case_entry["case_id"],
        "sensitivity_sweeps": sensitivity_results,
        "uncertainty_propagation": uq_results,
        "clinical_use": False,
        "scientific_disclaimer": DISCLAIMER,
    }
    if out_dir is not None:
        atomic_write_json(Path(out_dir) / f"{case_entry['case_id']}_sensitivity_uq.json", report)
    return report
