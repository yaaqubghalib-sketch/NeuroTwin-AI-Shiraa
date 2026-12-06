"""Standalone NEUOMA Scientific Biophysics Engine (RC1 Frozen Release).

Strictly separate from Legacy Reference. Implements:
- Physical-unit Reaction-Diffusion (mm, day) with optional T1 median white/grey D(x)
- Temozolomide (TMZ) reduced 1-compartment PK-PD
- Synthetic Gaussian Linear-Quadratic (LQ) fractionated model (external RTDOSE blocked per R01)
- Resection with persistent resection cavity
- Atomic relative-path exports and full job/case provenance tracking (R02, R07)
"""
from __future__ import annotations

from dataclasses import asdict, dataclass
import json
import math
import os
from pathlib import Path
import sys
import uuid
import nibabel as nib
import numpy as np

from pk_pd_tmz import instantaneous_pd_rate, pk_pd_step
from radiobiology_lq import DOSE_SOURCE_SYNTHETIC, build_fraction_dose_field, lq_survival
from reaction_diffusion import ConservativeFlux, GridPrepared, build_diffusivity_field, prepare_roi, validate_nifti_geometry
from surgical_resection import build_resection_mask

RELEASE_ROOT = Path(__file__).resolve().parents[1]

SCENARIOS = {
    "baseline": (),
    "chemo": ("chemo",),
    "radiation": ("radiation",),
    "combined": ("chemo", "radiation"),
    "resection": ("resection",),
    "resection_chemo": ("resection", "chemo"),
    "resection_radiation": ("resection", "radiation"),
    "resection_combined": ("resection", "chemo", "radiation"),
}

DISCLAIMER = (
    "Research-only mathematical model (RC1). Parameters are exploratory and uncalibrated for individual patients; "
    "initial occupancy/probabilities are NOT calibrated clinical tumor cell density; radiation is synthetic Gaussian (NOT RTDOSE)."
)


def resolve_release_path(path_str: str | Path) -> Path:
    """Resolve relative paths cleanly against RELEASE_ROOT for full portability (R07)."""
    p = Path(path_str)
    return p if p.is_absolute() else (RELEASE_ROOT / p).resolve()


def to_release_rel(path_obj: Path) -> str:
    """Convert path inside RELEASE_ROOT to portable POSIX relative path."""
    try:
        return Path(path_obj).resolve().relative_to(RELEASE_ROOT.resolve()).as_posix()
    except ValueError:
        return Path(path_obj).as_posix()


def atomic_write_json(path: Path, obj: dict) -> None:
    """Write JSON atomically via temp file + os.replace to prevent partial reads by Godot (R02)."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    os.replace(tmp, path)


@dataclass(frozen=True)
class SimulationConfig:
    duration_days: float = 14.0
    dt_days: float = 0.2
    frame_count: int = 9
    D: float = 0.06
    d_white_matter: float = 0.08
    d_grey_matter: float = 0.02
    use_tissue_diffusion: bool = True
    rho: float = 0.045
    K: float = 1.0
    half_life_hours: float = 1.8
    exposure: float = 1.0
    emax: float = 0.3
    ec50: float = 0.5
    alpha: float = 0.2
    beta: float = 0.025
    fraction_peak_gy: float = 1.0
    sigma_mm: float = 12.0
    resection_radius_mm: float = 10.0
    resection_axis_scale: tuple[float, float, float] = (1.0, 1.0, 1.0)
    exclude_cavity: bool = True
    occupancy_threshold: float = 0.2
    initial_proxy_scale: float = 0.65
    chemo_times: tuple[float, ...] = (1.0, 2.0, 3.0, 4.0, 5.0)
    radiation_times: tuple[float, ...] = (2.0, 4.0, 6.0, 8.0, 10.0)
    resection_time: float = 0.0
    margin_mm: float = 15.0

    def validate(self) -> None:
        for k in ("duration_days", "dt_days", "K", "half_life_hours", "ec50", "sigma_mm", "resection_radius_mm"):
            v = float(getattr(self, k))
            if not np.isfinite(v) or v <= 0:
                raise ValueError(f"Invalid positive parameter {k}={v}")
        for k in ("D", "d_white_matter", "d_grey_matter", "rho", "exposure", "emax", "alpha", "beta", "fraction_peak_gy", "margin_mm"):
            v = float(getattr(self, k))
            if not np.isfinite(v) or v < 0:
                raise ValueError(f"Invalid non-negative parameter {k}={v}")
        if not isinstance(self.frame_count, int) or self.frame_count < 2:
            raise ValueError("frame_count must be integer >= 2")
        if not (0.0 < float(self.occupancy_threshold) <= 1.0):
            raise ValueError("occupancy_threshold must be in (0, 1]")
        if not (0.0 < float(self.initial_proxy_scale) <= 1.0):
            raise ValueError("initial_proxy_scale must be in (0, 1]")
        scales = np.asarray(self.resection_axis_scale, dtype=np.float64)
        if scales.shape != (3,) or not np.isfinite(scales).all() or np.any(scales <= 0):
            raise ValueError("Invalid resection_axis_scale")
        if not np.isfinite(self.resection_time) or self.resection_time < 0:
            raise ValueError("Invalid resection_time")
        for ename, events in (("chemo_times", self.chemo_times), ("radiation_times", self.radiation_times)):
            if any((not np.isfinite(t) or t < 0) for t in events):
                raise ValueError(f"Invalid negative/non-finite event time in {ename}")
            if len(events) != len(set(float(t) for t in events)):
                raise ValueError(f"Duplicate event time rejected in {ename}: {events}")


def load_prepared_from_contract(case_entry: dict, margin_mm: float = 15.0) -> tuple[GridPrepared, np.ndarray]:
    """Load canonical NIfTI masks from Medical Data Contracts and enforce full header geometry parity (R05)."""
    paths = case_entry["paths"]
    tc_im = nib.as_closest_canonical(nib.load(str(resolve_release_path(paths["TC"]))))
    tc_data, tc_aff, tc_spacing = validate_nifti_geometry(tc_im, "TC")
    if not np.isin(tc_data, (0, 1)).all():
        raise ValueError("TC mask must be binary {0, 1}")
    tc = tc_data > 0

    sup_im = nib.as_closest_canonical(nib.load(str(resolve_release_path(paths["brain_support"]))))
    sup_data, _, _ = validate_nifti_geometry(sup_im, "brain_support", expected_shape=tc.shape, expected_affine=tc_aff)
    if not np.isin(sup_data, (0, 1)).all():
        raise ValueError("brain_support mask must be binary {0, 1}")
    sup = sup_data > 0

    t1_vol = None
    if paths.get("t1"):
        t1_p = resolve_release_path(paths["t1"])
        if t1_p.exists():
            t1_im = nib.as_closest_canonical(nib.load(str(t1_p)))
            t1_data, _, _ = validate_nifti_geometry(t1_im, "t1", expected_shape=tc.shape, expected_affine=tc_aff)
            t1_vol = t1_data.astype(np.float32)

    prep = prepare_roi(tc, sup, tc_aff, tc_spacing, margin_mm=margin_mm, t1_volume=t1_vol)
    return prep, tc_aff


def simulate_trajectory(
    prepared: GridPrepared,
    cfg: SimulationConfig,
    scenario: str,
    initial_field_override: np.ndarray | None = None,
    external_rtdose_gy: np.ndarray | None = None,
    anatomical_resection_mask: np.ndarray | None = None,
    collect_frames: bool = True,
) -> dict:
    """Run one deterministic PDE trajectory with pre-clipping bounds verification (R06)."""
    cfg.validate()
    if external_rtdose_gy is not None:
        raise PermissionError("P0 DISABLED (R01): External RTDOSE is disabled in NEUOMA RC1.")
    if scenario not in SCENARIOS:
        raise ValueError(f"Unknown scenario: {scenario}")

    active = SCENARIOS[scenario]
    domain = prepared.support.copy()

    if initial_field_override is not None:
        init_arr = np.asarray(initial_field_override, dtype=np.float32)
        if init_arr.shape != domain.shape or not np.isfinite(init_arr).all() or init_arr.min() < 0 or init_arr.max() > cfg.K:
            raise ValueError("initial_field_override must match shape, be finite, and stay in [0, K]")
        field = (init_arr * domain).astype(np.float32)
    else:
        field = (prepared.tc.astype(np.float32) * float(cfg.initial_proxy_scale)).astype(np.float32)

    d_field, diff_mode = build_diffusivity_field(
        domain,
        t1_crop=prepared.t1_crop,
        d_scalar=cfg.D,
        d_white_matter=cfg.d_white_matter,
        d_grey_matter=cfg.d_grey_matter,
        use_tissue_diffusion=cfg.use_tissue_diffusion,
    )
    offsets2 = prepared.offsets2_mm()
    dose, dose_source = (
        build_fraction_dose_field(offsets2, domain, cfg.sigma_mm, cfg.fraction_peak_gy, external_rtdose_gy=None)
        if "radiation" in active
        else (np.zeros_like(field), "NONE")
    )
    rx = (
        build_resection_mask(offsets2, domain, cfg.resection_radius_mm, cfg.resection_axis_scale, anatomical_resection_mask)
        if "resection" in active
        else np.zeros(domain.shape, dtype=bool)
    )

    frame_times = np.linspace(0.0, cfg.duration_days, cfg.frame_count).tolist()
    events: dict[float, list[str]] = {}
    for name, times in (("resection", (cfg.resection_time,)), ("chemo", cfg.chemo_times), ("radiation", cfg.radiation_times)):
        if name in active:
            for t in times:
                if 0.0 <= t <= cfg.duration_days:
                    events.setdefault(float(t), []).append(name)

    timeline = sorted(set(frame_times) | events.keys())
    frame_idx = {t: i for i, t in enumerate(frame_times)}
    flux = ConservativeFlux(domain, prepared.spacing, d_field) if float(d_field.max()) > 0 else None

    d_rate = 2.0 * float(d_field.max()) * float(np.sum(1.0 / (prepared.spacing ** 2)))
    rate = d_rate + cfg.rho
    max_step = min(cfg.dt_days, 0.8 / rate) if rate > 0 else cfg.dt_days

    t_cur = 0.0
    c_drug = 0.0
    accumulated_dose = np.zeros_like(dose)
    series, event_log, frames = [], [], []
    resection_metrics = {}
    preclip_min, preclip_max = float(field.min()), float(field.max())

    for target in timeline:
        nsteps = math.ceil((target - t_cur) / max_step)
        if nsteps > 0:
            step = (target - t_cur) / nsteps
            for _ in range(nsteps):
                change = cfg.rho * field * (1.0 - field / cfg.K)
                if flux is not None:
                    change += flux(field)
                next_field = field + step * change
                if not np.isfinite(next_field).all():
                    raise RuntimeError("Non-finite density encountered before clipping")
                cur_min, cur_max = float(next_field.min()), float(next_field.max())
                preclip_min = min(preclip_min, cur_min)
                preclip_max = max(preclip_max, cur_max)
                if cur_min < -1e-5 or cur_max > cfg.K + 1e-5:
                    raise RuntimeError(f"Pre-clipping bounds violation: min={cur_min}, max={cur_max}")
                field = np.clip(next_field, 0.0, cfg.K)
                if c_drug > 0:
                    c_drug, integ = pk_pd_step(c_drug, step, cfg.half_life_hours, cfg.emax, cfg.ec50)
                    field *= math.exp(-integ)
        t_cur = target

        for ev in events.get(target, ()):
            if ev == "resection":
                tc_cnt = max(1, int(np.count_nonzero(prepared.tc)))
                rm_cnt = int(np.count_nonzero(prepared.tc & rx))
                resection_metrics = {
                    "time_days": t_cur,
                    "tc_removed_mm3": rm_cnt * prepared.voxel_mm3,
                    "tc_extent_percent": 100.0 * rm_cnt / tc_cnt,
                    "proxy_removed_mm3": float(field[rx].sum(dtype=np.float64) * prepared.voxel_mm3),
                    "persistent_cavity": bool(cfg.exclude_cavity),
                }
                field[rx] = 0.0
                if cfg.exclude_cavity:
                    domain &= ~rx
                    flux = ConservativeFlux(domain, prepared.spacing, d_field) if float(d_field.max()) > 0 else None
            elif ev == "chemo":
                c_drug += cfg.exposure
            elif ev == "radiation":
                surv = lq_survival(dose, cfg.alpha, cfg.beta)
                field *= surv
                accumulated_dose += dose
            event_log.append({"event": ev, "time_days": t_cur})

        if not np.isfinite(field).all() or field.min() < -1e-6 or field.max() > cfg.K + 1e-6:
            raise RuntimeError("Post-event field out of [0, K] bounds")

        series.append({
            "time_days": round(t_cur, 6),
            "density_integral_mm3": float(field.sum(dtype=np.float64) * prepared.voxel_mm3),
            "occupancy_mm3": float(np.count_nonzero(field >= cfg.occupancy_threshold) * prepared.voxel_mm3),
            "relative_concentration": float(c_drug),
            "pd_rate_per_day": instantaneous_pd_rate(c_drug, cfg.emax, cfg.ec50),
        })
        if collect_frames and target in frame_idx:
            frames.append((f"f{frame_idx[target]:02d}", float(t_cur), field.copy()))

    return {
        "scenario": scenario,
        "series": series,
        "events": event_log,
        "frames": frames,
        "final_density": field,
        "resection_metrics": resection_metrics,
        "diffusivity_mode": diff_mode,
        "dose_source": dose_source,
        "stability_max_step_days": float(max_step),
        "preclip_bounds": {"min": preclip_min, "max": preclip_max},
        "config": asdict(cfg),
    }


def _export_frames_and_glbs(
    frames: list[tuple[str, float, np.ndarray]],
    prepared: GridPrepared,
    out_dir: Path,
    scenario: str,
    build_glbs: bool = True,
) -> list[dict]:
    """Export volumetric NIfTI frames and Sarouri 4D GLBs with portable relative paths."""
    nii_dir = out_dir / "frames_nifti"
    nii_dir.mkdir(parents=True, exist_ok=True)
    engine_4d = None
    if build_glbs:
        sar_root = RELEASE_ROOT / "Source Code" / "sarouri_4d"
        if sar_root.exists():
            if str(sar_root) not in sys.path:
                sys.path.insert(0, str(sar_root))
            from src.engine_4d.twin_4d import DigitalTwin4DEngine

            sup_pts = np.argwhere(prepared.support)
            c_vox = sup_pts.mean(axis=0) if len(sup_pts) else (np.array(prepared.support.shape) * 0.5)
            brain_center = nib.affines.apply_affine(prepared.affine, c_vox).tolist()
            engine_4d = DigitalTwin4DEngine(str(out_dir / "glb_cache"), brain_center, scale_mm_to_godot=0.01)

    exported = []
    for label, t_day, arr in frames:
        nii_p = nii_dir / f"{scenario}_{label}.nii.gz"
        im = nib.Nifti1Image(arr.astype(np.float32), prepared.affine)
        im.header.set_xyzt_units("mm")
        nib.save(im, str(nii_p))
        entry = {"frame_label": label, "time_days": t_day, "nifti_path": to_release_rel(nii_p)}
        if engine_4d is not None:
            entry["metrics_4d"] = engine_4d.compute_frame_metrics(arr, prepared.affine)
            glb_res = engine_4d.get_or_build_frame_glb(
                scenario_id=scenario, frame_id=label, file_path=str(nii_p), affine_ras=prepared.affine, thresholds=(0.5, 0.1)
            )
            if glb_res.get("glb_path"):
                glb_res["glb_path"] = to_release_rel(Path(glb_res["glb_path"]))
            entry["glb"] = glb_res
        exported.append(entry)
    return exported


def _cfg_from_dict(params_dict: dict | None) -> SimulationConfig:
    if not params_dict:
        return SimulationConfig()
    valid = {f.name for f in SimulationConfig.__dataclass_fields__.values()}
    clean = {}
    for k, v in params_dict.items():
        if k in valid:
            if k in ("chemo_times", "radiation_times", "resection_axis_scale") and isinstance(v, list):
                v = tuple(float(x) for x in v)
            clean[k] = v
    return SimulationConfig(**clean)


def run_scientific_simulation(
    case_entry: dict,
    scenario: str = "resection_combined",
    params_dict: dict | None = None,
    external_rtdose_path: str | None = None,
    out_dir: Path | None = None,
    build_glbs: bool = True,
    job_id: str | None = None,
    request_generation_id: int = 0,
) -> dict:
    """Public API: run one volumetric scientific simulation with immutable provenance."""
    if external_rtdose_path is not None:
        raise PermissionError("P0 DISABLED (R01): external_rtdose_path is disabled in NEUOMA RC1.")

    cfg = _cfg_from_dict(params_dict)
    prep, _ = load_prepared_from_contract(case_entry, margin_mm=cfg.margin_mm)
    sim = simulate_trajectory(prep, cfg, scenario, external_rtdose_gy=None, collect_frames=True)
    jid = job_id or str(uuid.uuid4())

    exported_frames = []
    if out_dir is not None:
        out_p = Path(out_dir)
        out_p.mkdir(parents=True, exist_ok=True)
        exported_frames = _export_frames_and_glbs(sim["frames"], prep, out_p, scenario, build_glbs=build_glbs)

    res = {
        "job_id": jid,
        "request_generation_id": int(request_generation_id),
        "case_id": case_entry["case_id"],
        "scenario": scenario,
        "diffusivity_mode": sim["diffusivity_mode"],
        "dose_source": sim["dose_source"],
        "stability_max_step_days": sim["stability_max_step_days"],
        "preclip_bounds": sim["preclip_bounds"],
        "resection_metrics": sim["resection_metrics"],
        "parameter_snapshot": sim["config"],
        "result_provenance": {
            "engine_version": "NEUOMA_Scientific_RC1",
            "case_id": case_entry["case_id"],
            "job_id": jid,
            "request_generation_id": int(request_generation_id),
            "dose_source": sim["dose_source"],
            "diffusivity_mode": sim["diffusivity_mode"],
            "occupancy_threshold": cfg.occupancy_threshold,
            "glb_thresholds": [0.5, 0.1],
            "clinical_use": False,
        },
        "series": sim["series"],
        "events": sim["events"],
        "frames": exported_frames,
        "final_occupancy_mm3": sim["series"][-1]["occupancy_mm3"],
        "final_density_integral_mm3": sim["series"][-1]["density_integral_mm3"],
        "parameter_provenance": "EXPLORATORY_UN_CALIBRATED_DEFAULTS",
        "clinical_use": False,
        "research_only_warning": DISCLAIMER,
    }
    if out_dir is not None:
        atomic_write_json(Path(out_dir) / "simulation_result.json", res)
    return res


def run_parallel_treatment_futures(
    case_entry: dict,
    scenarios: tuple[str, ...] = ("baseline", "chemo", "radiation", "resection_combined"),
    params_dict: dict | None = None,
    external_rtdose_path: str | None = None,
    out_dir: Path | None = None,
    build_glbs: bool = True,
    job_id: str | None = None,
    request_generation_id: int = 0,
) -> dict:
    """Public API: compute concurrent volumetric futures with atomic publication and case provenance."""
    if external_rtdose_path is not None:
        raise PermissionError("P0 DISABLED (R01): external_rtdose_path is disabled in NEUOMA RC1.")

    cfg = _cfg_from_dict(params_dict)
    prep, _ = load_prepared_from_contract(case_entry, margin_mm=cfg.margin_mm)
    jid = job_id or str(uuid.uuid4())
    futures = {}

    for sc in scenarios:
        sim = simulate_trajectory(prep, cfg, sc, external_rtdose_gy=None, collect_frames=True)
        sc_frames = []
        if out_dir is not None:
            sc_frames = _export_frames_and_glbs(sim["frames"], prep, Path(out_dir) / sc, sc, build_glbs=build_glbs)
        futures[sc] = {
            "scenario": sc,
            "dose_source": sim["dose_source"],
            "diffusivity_mode": sim["diffusivity_mode"],
            "preclip_bounds": sim["preclip_bounds"],
            "resection_metrics": sim["resection_metrics"],
            "series": sim["series"],
            "events": sim["events"],
            "frames": sc_frames,
            "final_occupancy_mm3": sim["series"][-1]["occupancy_mm3"],
            "final_density_integral_mm3": sim["series"][-1]["density_integral_mm3"],
        }

    bundle = {
        "contract_version": "yaaqub-parallel-futures-rc1",
        "job_id": jid,
        "request_generation_id": int(request_generation_id),
        "case_id": case_entry["case_id"],
        "scenarios": list(scenarios),
        "frame_count": cfg.frame_count,
        "duration_days": cfg.duration_days,
        "occupancy_threshold": cfg.occupancy_threshold,
        "glb_thresholds": [0.5, 0.1],
        "parameter_snapshot": asdict(cfg),
        "result_provenance": {
            "engine_version": "NEUOMA_Scientific_RC1",
            "case_id": case_entry["case_id"],
            "job_id": jid,
            "request_generation_id": int(request_generation_id),
            "clinical_use": False,
        },
        "futures": futures,
        "clinical_use": False,
        "research_only_warning": DISCLAIMER,
    }
    if out_dir is not None:
        atomic_write_json(Path(out_dir) / "parallel_futures_contract.json", bundle)
    return bundle
